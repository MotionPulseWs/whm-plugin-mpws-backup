# WHM Custom Backup Plugin

Plugin para WHM/cPanel que reemplaza el orden aleatorio del backup nativo por un sistema ordenado de **menor a mayor tamaño**, con control dinámico de espacio en disco antes de comprimir cada cuenta.

---

## El problema que resuelve

WHM comprime cuentas en orden aleatorio y no verifica espacio disponible antes de comprimir la siguiente. En servidores con cuentas grandes (30–40GB), esto puede causar que el disco se llene mientras los archivos esperan subirse a S3, generando errores de espacio.

## La solución

1. **Ordena las cuentas de menor a mayor** — las cuentas pesadas van al final, sin cola acumulada
2. **Verifica espacio antes de cada compresión** — si no hay suficiente espacio (tamaño de cuenta + 10GB buffer), pausa y espera
3. **Espera automáticamente** — detecta cuando WHM sube un archivo a S3 y libera espacio, luego continúa
4. **WHM sigue manejando** la subida a S3, retención de días y eliminación local

---

## Estructura del repositorio

```
whm-custom-backup/
├── install.sh                          # Instalador
├── uninstall.sh                        # Desinstalador
├── scripts/
│   └── backup_manager.sh              # Orquestador principal (bash)
├── plugin/
│   └── custombackup.pl                # Interfaz web WHM (Perl/CGI)
├── conf/
│   └── custombackup.conf.example      # Ejemplo de configuración
└── docs/
    └── README.md                       # Este archivo
```

---

## Requisitos

- CloudLinux / AlmaLinux / CentOS 8+
- cPanel/WHM instalado
- Acceso root por SSH
- S3 configurado en WHM como destino adicional de backup
- `bc` instalado (el instalador lo instala automáticamente)

---

## Instalación

```bash
# 1. Clonar el repositorio
git clone https://github.com/TU_USUARIO/whm-custom-backup.git
cd whm-custom-backup

# 2. Dar permisos al instalador
chmod +x install.sh uninstall.sh scripts/backup_manager.sh

# 3. Ejecutar como root
sudo ./install.sh
```

---

## Configuración

Después de instalar, accede al plugin en WHM:

```
Home > Backup > Custom Backup
```

O directamente:
```
https://TU_SERVIDOR:2087/cgi/custombackup/index.cgi
```

### Opciones configurables desde la interfaz

| Opción | Descripción | Default |
|--------|-------------|---------|
| Plugin activo | Habilita/deshabilita el cron | Desactivado |
| Días de backup | Días de la semana | Lun–Sáb |
| Hora de inicio | Hora del backup | 2:00 AM |
| Buffer mínimo | GB extra sobre tamaño de cuenta | 10 GB |

### Deshabilitar backup nativo de WHM

Para evitar conflictos, deshabilita el backup automático de WHM:

```
WHM > Backup > Backup Configuration > Backup Status > Disabled
```

El plugin manejará la compresión; WHM seguirá subiendo a S3 si lo configuras correctamente.

---

## Cómo funciona internamente

```
Inicio
  │
  ├─ Listar todas las cuentas cPanel
  ├─ Medir tamaño de cada cuenta (home + BD)
  ├─ Ordenar de menor a mayor
  │
  └─ Para cada cuenta:
       ├─ ¿Espacio libre >= tamaño_cuenta + 10GB?
       │    ├─ SÍ → Comprimir con /scripts/pkgacct
       │    └─ NO → Esperar (loop cada 30s)
       │              └─ ¿WHM subió algo a S3 y liberó espacio?
       │                   └─ SÍ → Continuar
       │
       └─ WHM detecta el archivo comprimido y lo sube a S3
          └─ WHM elimina el archivo local después de subir
             └─ WHM aplica retención de 4 días en S3
```

---

## Logs

```bash
# Log del día actual
tail -f /usr/local/cpanel/logs/custombackup/backup_$(date +%Y-%m-%d).log

# Log del cron
tail -f /usr/local/cpanel/logs/custombackup/cron.log
```

---

## Archivos en el servidor (post-instalación)

| Ruta | Descripción |
|------|-------------|
| `/usr/local/cpanel/scripts/custombackup/backup_manager.sh` | Script principal |
| `/usr/local/cpanel/cgi/custombackup/index.cgi` | Interfaz WHM |
| `/usr/local/cpanel/var/custombackup/custombackup.conf` | Configuración activa |
| `/usr/local/cpanel/var/custombackup/status.json` | Estado en tiempo real |
| `/usr/local/cpanel/logs/custombackup/` | Directorio de logs |
| `/etc/cron.d/custombackup` | Cron del plugin |

---

## Desinstalación

```bash
sudo ./uninstall.sh
```

---

## Notas importantes

- El plugin **no modifica** la configuración de S3 en WHM
- La **retención de 4 días** en S3 la sigue manejando WHM
- Los backups existentes en `/backupLocal` y en S3 **no son afectados** por la instalación ni desinstalación
- Si el disco se llena durante la espera por más de **2 horas**, el plugin omite esa cuenta y continúa con la siguiente

---

## Soporte y contribuciones

Si encuentras un bug o tienes una mejora, abre un Issue o Pull Request en el repositorio.
# whm-plugin-mpws-backup
