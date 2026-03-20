<?php
// MotionPulse Custom Backup - Interfaz WHM
// Solo accesible por root

if ($_SERVER['REMOTE_USER'] !== 'root') {
    die('<h1>Acceso denegado</h1>');
}

$script = '/root/backup_ordenado_whm.sh';
$logfile = '/var/log/backup_ordenado.log';

echo '<!DOCTYPE html><html><head><meta charset="utf-8"><title>MotionPulse Custom Backup</title>';
echo '<style>body{font-family:Arial;margin:40px;background:#f8f9fa;}table{border-collapse:collapse;width:100%;}th,td{border:1px solid #ddd;padding:12px;text-align:left;}th{background:#2c3e50;color:white;}button{padding:15px 30px;font-size:18px;background:#27ae60;color:white;border:none;border-radius:8px;cursor:pointer;}button:hover{background:#219653;}</style></head><body>';

echo '<h1>MotionPulse Custom Backup</h1>';

// Mostrar lista ordenada
echo '<h2>Cuentas ordenadas (small → big)</h2>';
echo '<table><tr><th>Tamaño (GB)</th><th>Cuenta</th></tr>';
$output = shell_exec("$script --preview");
$lines = explode("\n", trim($output));
foreach ($lines as $line) {
    if (strpos($line, '|') !== false) {
        list($size, $user) = explode('|', trim($line));
        echo "<tr><td>$size</td><td>$user</td></tr>";
    }
}
echo '</table>';

// Botón Ejecutar
echo '<br><form method="post"><button type="submit" name="run">🚀 Ejecutar Backup Ahora</button></form>';

if (isset($_POST['run'])) {
    echo '<h2>Ejecutando backup ordenado...</h2><pre>';
    echo shell_exec("$script 2>&1");
    echo '</pre><p><strong>✅ Backup iniciado. Revisa el log abajo.</strong></p>';
}

// Mostrar último log
echo '<h2>Últimas líneas del log</h2><pre>';
echo shell_exec("tail -30 $logfile");
echo '</pre></body></html>';
?>