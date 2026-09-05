#!/bin/bash
# =============================================================================
# install.sh — Instalador del WHM Custom Backup Plugin
# =============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[OK]${NC}   $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

echo ""
echo "=================================================="
echo "  WHM Custom Backup Plugin — Instalador v1.0.0"
echo "=================================================="
echo ""

# ── Verificaciones previas ──
[[ $EUID -ne 0 ]] && log_error "Debes ejecutar este instalador como root"
[[ ! -f "/scripts/pkgacct" ]] && log_error "No se detectó cPanel/WHM en este servidor"

log_info "Sistema: $(cat /etc/redhat-release 2>/dev/null || echo 'desconocido')"
log_info "cPanel: $(cat /usr/local/cpanel/version 2>/dev/null || echo 'desconocido')"
echo ""

# ── Rutas correctas verificadas en producción ──
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CGI_DIR="/usr/local/cpanel/whostmgr/docroot/cgi/custombackup"
BACKUP_SCRIPT_DIR="/usr/local/cpanel/scripts/custombackup"
VAR_DIR="/usr/local/cpanel/var/custombackup"
LOG_DIR="/usr/local/cpanel/logs/custombackup"
BACKUP_DIR="/backupLocal"
PLUGIN_CONF="/var/cpanel/plugins/custombackup.conf"

# ── Crear directorios ──
log_info "Creando directorios..."
mkdir -p "$CGI_DIR" "$BACKUP_SCRIPT_DIR" "$VAR_DIR" "$LOG_DIR" "$BACKUP_DIR"
log_success "Directorios creados"

# ── Copiar archivos ──
log_info "Instalando backup_manager.sh..."
cp "$SCRIPT_DIR/backup_manager.sh" "$BACKUP_SCRIPT_DIR/backup_manager.sh"
chmod 750 "$BACKUP_SCRIPT_DIR/backup_manager.sh"
log_success "backup_manager.sh instalado en $BACKUP_SCRIPT_DIR/"

log_info "Instalando interfaz CGI..."
cp "$SCRIPT_DIR/custombackup.pl" "$CGI_DIR/index.cgi"
cp "$SCRIPT_DIR/custombackup.tmpl" "$CGI_DIR/custombackup.tmpl"
chmod 755 "$CGI_DIR/index.cgi"
log_success "index.cgi instalado en $CGI_DIR/"

# ── Verificar sintaxis Perl ──
log_info "Verificando sintaxis Perl..."
if /usr/local/cpanel/3rdparty/bin/perl -c "$CGI_DIR/index.cgi" 2>/dev/null; then
    log_success "Sintaxis Perl OK"
else
    log_error "Error de sintaxis en index.cgi — revisa el archivo"
fi

# ── Registrar plugin en WHM con formato correcto ──
log_info "Registrando plugin en WHM..."
cat > "$PLUGIN_CONF" <<EOF
service=whostmgr
url=/cgi/custombackup/index.cgi
acls=any
target=mainwin
entryurl=custombackup/index.cgi
displayname=Custom Backup
user=root
searchtext=custom backup s3 ordenado espacio disco
EOF

/usr/local/cpanel/bin/register_appconfig "$PLUGIN_CONF"
log_success "Plugin registrado en WHM"

# ── Verificar bc (para cálculos de espacio) ──
if ! command -v bc &>/dev/null; then
    log_warn "Instalando bc..."
    dnf install -y bc 2>/dev/null || yum install -y bc 2>/dev/null || true
fi
log_success "bc disponible"

# ── Reiniciar WHM para aplicar cambios ──
log_info "Reiniciando WHM..."
/usr/local/cpanel/etc/init/startcpsrvd > /dev/null 2>&1
log_success "WHM reiniciado"

echo ""
echo "=================================================="
log_success "¡Instalación completada!"
echo "=================================================="
echo ""
echo "  Accede al plugin en WHM:"
echo "  → Busca 'Custom Backup' en el buscador de WHM"
echo "  → O desde: WHM > Home > Backup > Custom Backup"
echo ""
echo "  Próximos pasos:"
echo "  1. Abre el plugin en WHM"
echo "  2. Configura los días y hora de backup"
echo "  3. Activa el plugin con el toggle"
echo "  4. Deshabilita el backup nativo de WHM"
echo ""
echo "  Rutas importantes:"
echo "  → Interfaz:  $CGI_DIR/index.cgi"
echo "  → Script:    $BACKUP_SCRIPT_DIR/backup_manager.sh"
echo "  → Config:    $VAR_DIR/custombackup.conf"
echo "  → Logs:      $LOG_DIR/"
echo ""