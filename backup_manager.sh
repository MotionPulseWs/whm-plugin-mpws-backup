#!/bin/bash
# =============================================================================
# backup_manager.sh — Orquestador principal de backups
# WHM Custom Backup Plugin
# =============================================================================
# Descripción:
#   Reemplaza el orden aleatorio de WHM comprimiendo cuentas de mayor a menor.
#   Verifica espacio disponible antes de cada compresión y pausa si es necesario.
#   WHM sigue manejando la subida a S3, retención y eliminación local.
# =============================================================================

set -euo pipefail

# -----------------------------------------------------------------------------
# CONFIGURACIÓN
# -----------------------------------------------------------------------------
CONF_FILE="/usr/local/cpanel/var/custombackup/custombackup.conf"
LOG_FILE="/usr/local/cpanel/logs/custombackup/backup_$(date +%Y-%m-%d).log"
STATUS_FILE="/usr/local/cpanel/var/custombackup/status.json"
LOCK_FILE="/var/run/custombackup.lock"
BACKUP_DIR="/backupLocal"
BUFFER_GB=10  # valor por defecto, se sobreescribe abajo si custombackup.conf lo define

# Si existe config guardada desde la UI, usar buffer_gb de ahí en vez del default
if [[ -f "$CONF_FILE" ]]; then
    conf_buffer=$(grep -E '^\s*buffer_gb\s*=' "$CONF_FILE" | tail -1 | cut -d= -f2 | tr -d '[:space:]')
    [[ "$conf_buffer" =~ ^[0-9]+$ ]] && BUFFER_GB="$conf_buffer"
fi

# -----------------------------------------------------------------------------
# FUNCIONES DE UTILIDAD
# -----------------------------------------------------------------------------

log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    # >&2 (no stdout): get_accounts_sorted() se captura por sustitucion de
    # proceso via mapfile en run_backup(), y tee hacia stdout se colaba en
    # ese array como si fueran cuentas — reventaba pkgacct con basura.
    echo "[$timestamp] [$level] $message" | tee -a "$LOG_FILE" >&2
}

log_info()    { log "INFO " "$@"; }
log_warn()    { log "WARN " "$@"; }
log_error()   { log "ERROR" "$@"; }
log_success() { log "OK   " "$@"; }

update_status() {
    local state="$1"
    local current_account="$2"
    local message="$3"
    local free_space
    free_space=$(get_free_space_gb)

    cat > "$STATUS_FILE" <<EOF
{
    "state": "$state",
    "current_account": "$current_account",
    "message": "$message",
    "free_space_gb": $free_space,
    "timestamp": "$(date '+%Y-%m-%d %H:%M:%S')",
    "pid": $$
}
EOF
}

# -----------------------------------------------------------------------------
# FUNCIONES DE ESPACIO EN DISCO
# -----------------------------------------------------------------------------

# Retorna espacio libre en GB (entero)
get_free_space_gb() {
    df -BG "$BACKUP_DIR" 2>/dev/null | awk 'NR==2 {gsub("G","",$4); print $4}' || echo "0"
}

# Retorna el tamaño de una cuenta cPanel en GB (con decimales)
get_account_size_gb() {
    local user="$1"
    local home_dir
    home_dir=$(getent passwd "$user" | cut -d: -f6)

    if [[ -z "$home_dir" || ! -d "$home_dir" ]]; then
        echo "0"
        return
    fi

    # Suma directorio home + bases de datos del usuario. cPanel nombra las DBs
    # como "usuario" o "usuario_algo" — no asumir que el usuario de MySQL
    # coincide con el usuario de cPanel (mysql.db casi nunca lo hace, por eso
    # esto antes devolvía NULL y tronaba el script con set -u).
    local home_size db_size total_kb
    home_size=$(du -sk "$home_dir" 2>/dev/null | awk '{print $1}' || echo "0")
    db_size=$(mysql -N -e "SELECT COALESCE(SUM(data_length + index_length), 0) FROM information_schema.tables WHERE table_schema = '$user' OR table_schema LIKE '${user}\_%';" 2>/dev/null)
    [[ "$db_size" =~ ^[0-9]+$ ]] || db_size=0

    total_kb=$((home_size + db_size / 1024))
    echo "scale=2; $total_kb / 1048576" | bc
}

# Verifica si hay espacio suficiente para la siguiente cuenta
# Requiere: tamaño_cuenta_gb + BUFFER_GB de espacio libre
check_space() {
    local required_gb="$1"
    local free_gb
    free_gb=$(get_free_space_gb)
    local needed_gb
    needed_gb=$(echo "$required_gb + $BUFFER_GB" | bc | awk '{printf "%d", $1}')

    if [[ "$free_gb" -ge "$needed_gb" ]]; then
        return 0  # Hay espacio suficiente
    else
        return 1  # No hay espacio suficiente
    fi
}

# -----------------------------------------------------------------------------
# FUNCIONES DE MONITOREO DE SUBIDA A S3
# -----------------------------------------------------------------------------

# Retorna la lista de archivos actualmente en la carpeta de backup local
# WHM guarda los backups en /backupLocal/YYYY-MM-DD/accounts/usuario.tar.gz
get_local_backup_files() {
    local today
    today=$(date +%Y-%m-%d)
    find "$BACKUP_DIR/$today/accounts" -maxdepth 1 -name "*.tar.gz" 2>/dev/null | sort
}

# Espera hasta que WHM libere espacio subiendo archivos a S3
# Se detecta cuando algún archivo desaparece de la carpeta local
wait_for_space() {
    local required_gb="$1"
    local account_name="$2"
    local wait_interval=30  # segundos entre cada verificación
    local max_wait=7200      # máximo 2 horas esperando
    local elapsed=0
    local initial_files
    initial_files=$(get_local_backup_files | wc -l)

    log_warn "Espacio insuficiente para '$account_name' (necesita: ${required_gb}GB + ${BUFFER_GB}GB buffer). Esperando a que WHM suba archivos a S3..."
    update_status "waiting" "$account_name" "Esperando espacio libre — WHM subiendo archivos a S3"

    while true; do
        sleep "$wait_interval"
        elapsed=$((elapsed + wait_interval))

        local current_files
        current_files=$(get_local_backup_files | wc -l)
        local free_gb
        free_gb=$(get_free_space_gb)

        log_info "Esperando espacio... libre: ${free_gb}GB | archivos locales: $current_files | tiempo esperado: ${elapsed}s"

        # Verificar si ya hay espacio suficiente
        if check_space "$required_gb"; then
            log_success "Espacio liberado. Continuando con '$account_name' (libre: ${free_gb}GB)"
            return 0
        fi

        # Timeout de seguridad
        if [[ "$elapsed" -ge "$max_wait" ]]; then
            log_error "Timeout esperando espacio para '$account_name' después de ${max_wait}s. Abortando."
            update_status "error" "$account_name" "Timeout esperando espacio libre"
            return 1
        fi
    done
}

# -----------------------------------------------------------------------------
# FUNCIONES DE CUENTAS CPANEL
# -----------------------------------------------------------------------------

# Retorna lista de cuentas cPanel ordenadas de mayor a menor (usuario:tamaño_gb)
get_accounts_sorted() {
    log_info "Analizando tamaños de cuentas cPanel..."
    local accounts=()

    # Obtener todas las cuentas cPanel
    while IFS= read -r user; do
        [[ -z "$user" ]] && continue
        local size_gb
        size_gb=$(get_account_size_gb "$user")
        accounts+=("${size_gb}:${user}")
        log_info "  Cuenta: $user — ${size_gb}GB"
    done < <(ls /var/cpanel/users/ 2>/dev/null)

    # Ordenar de mayor a menor por tamaño: la cuenta más pesada se comprime
    # primero, cuando hay más espacio libre disponible, en vez de dejarla
    # para el final después de que otras hayan podido acumular espacio ocupado
    printf '%s\n' "${accounts[@]}" | sort -t: -k1 -rn
}

# -----------------------------------------------------------------------------
# FUNCIÓN PRINCIPAL DE BACKUP
# -----------------------------------------------------------------------------

run_backup() {
    local today
    today=$(date +%Y-%m-%d)

    # Crear directorio de backup del día si no existe
    mkdir -p "$BACKUP_DIR/$today"

    log_info "=================================================="
    log_info "Iniciando Custom Backup — $today"
    log_info "Directorio local: $BACKUP_DIR/$today"
    log_info "Espacio libre inicial: $(get_free_space_gb)GB"
    log_info "=================================================="

    update_status "running" "" "Analizando cuentas..."

    # Obtener cuentas ordenadas por tamaño
    local sorted_accounts
    mapfile -t sorted_accounts < <(get_accounts_sorted)

    local total=${#sorted_accounts[@]}
    local current=0

    log_info "Total de cuentas a respaldar: $total (ordenadas de mayor a menor)"
    log_info ""

    for entry in "${sorted_accounts[@]}"; do
        local size_gb="${entry%%:*}"
        local user="${entry##*:}"
        current=$((current + 1))

        log_info "--------------------------------------------------"
        log_info "[$current/$total] Cuenta: $user | Tamaño: ${size_gb}GB"
        log_info "Espacio libre actual: $(get_free_space_gb)GB"

        # Verificar espacio antes de comprimir
        if ! check_space "$size_gb"; then
            # No hay espacio, esperar a que WHM libere
            if ! wait_for_space "$size_gb" "$user"; then
                log_error "No se pudo procesar la cuenta '$user'. Continuando con la siguiente..."
                continue
            fi
        fi

        # Comprimir cuenta con pkgacct (mismo método que WHM)
        log_info "Comprimiendo cuenta '$user'..."
        update_status "compressing" "$user" "Comprimiendo [$current/$total] — ${size_gb}GB"

        if mkdir -p "$BACKUP_DIR/$today/accounts" && /scripts/pkgacct --backup --skipbwdata=1 "$user" "$BACKUP_DIR/$today/accounts" >> "$LOG_FILE" 2>&1; then
            log_success "Cuenta '$user' comprimida exitosamente"
        else
            log_error "Error al comprimir la cuenta '$user'"
            update_status "error" "$user" "Error al comprimir '$user'"
            # Continuar con la siguiente cuenta en lugar de abortar todo
            continue
        fi
    done

    log_info "=================================================="
    log_info "Proceso de compresión completado"
    log_info "WHM continuará subiendo los archivos a S3"
    log_info "Espacio libre final: $(get_free_space_gb)GB"
    log_info "=================================================="

    update_status "completed" "" "Compresión completada — WHM subiendo a S3"
}

# -----------------------------------------------------------------------------
# CONTROL DE EJECUCIÓN (LOCK)
# -----------------------------------------------------------------------------

acquire_lock() {
    if [[ -f "$LOCK_FILE" ]]; then
        local old_pid
        old_pid=$(cat "$LOCK_FILE")
        if kill -0 "$old_pid" 2>/dev/null; then
            log_error "Ya hay un backup en ejecución (PID: $old_pid). Abortando."
            exit 1
        else
            log_warn "Lock obsoleto encontrado (PID: $old_pid). Limpiando..."
            rm -f "$LOCK_FILE"
        fi
    fi
    echo $$ > "$LOCK_FILE"
    trap 'rm -f "$LOCK_FILE"; log_info "Proceso terminado."' EXIT
}

# -----------------------------------------------------------------------------
# ENTRADA PRINCIPAL
# -----------------------------------------------------------------------------

main() {
    # Crear directorios necesarios
    mkdir -p "$(dirname "$LOG_FILE")"
    mkdir -p "$(dirname "$STATUS_FILE")"
    mkdir -p "$BACKUP_DIR"

    # Verificar que se ejecuta como root
    if [[ $EUID -ne 0 ]]; then
        echo "ERROR: Este script debe ejecutarse como root" >&2
        exit 1
    fi

    # Verificar que cPanel está disponible
    if [[ ! -f "/scripts/pkgacct" ]]; then
        echo "ERROR: No se encontró /scripts/pkgacct. ¿Está instalado cPanel?" >&2
        exit 1
    fi

    acquire_lock
    run_backup
}

main "$@"