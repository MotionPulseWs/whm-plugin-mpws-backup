#!/bin/bash
# =============================================================================
# uninstall.sh — Desinstalador del WHM Custom Backup Plugin
# =============================================================================

set -euo pipefail

[[ $EUID -ne 0 ]] && echo "ERROR: Ejecutar como root" && exit 1

echo "Desinstalando WHM Custom Backup Plugin..."

# Detener proceso si está corriendo
LOCK_FILE="/var/run/custombackup.lock"
if [[ -f "$LOCK_FILE" ]]; then
    PID=$(cat "$LOCK_FILE")
    kill "$PID" 2>/dev/null && echo "Proceso detenido (PID: $PID)" || true
    rm -f "$LOCK_FILE"
fi

# Eliminar cron
rm -f /etc/cron.d/custombackup
echo "Cron eliminado"

# Eliminar archivos del plugin
rm -rf /usr/local/cpanel/scripts/custombackup
rm -rf /usr/local/cpanel/cgi/custombackup
rm -f  /usr/local/cpanel/whostmgr/docroot/cgi/custombackup.conf
rm -f  /usr/local/cpanel/whostmgr/docroot/cgi/addons/custombackup.conf
echo "Archivos del plugin eliminados"

# Preguntar si eliminar datos y logs
read -rp "¿Eliminar configuración y logs? (s/N): " confirm
if [[ "$confirm" =~ ^[Ss]$ ]]; then
    rm -rf /usr/local/cpanel/var/custombackup
    rm -rf /usr/local/cpanel/logs/custombackup
    echo "Configuración y logs eliminados"
fi

echo ""
echo "✅ Plugin desinstalado correctamente"
echo "   Los backups en /backupLocal y en S3 no fueron modificados"
