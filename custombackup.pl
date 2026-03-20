#!/usr/local/cpanel/3rdparty/bin/perl
# =============================================================================
# custombackup — Plugin WHM con template nativo
# =============================================================================

use strict;
use warnings;

use lib '/usr/local/cpanel';
require Cpanel::Form;
require Whostmgr::ACLS;
require Cpanel::Template;

# ── Verificar acceso root ──
Whostmgr::ACLS::init_acls();
if (!Whostmgr::ACLS::hasroot()) {
    print "Content-type: text/html\r\n\r\n";
    print "<h1>Acceso denegado</h1>";
    exit;
}

# ── Leer parámetros POST/GET ──
my %form = Cpanel::Form::parseform();

# ── Rutas ──
my $SCRIPT      = '/usr/local/cpanel/scripts/custombackup/backup_manager.sh';
my $VAR_DIR     = '/usr/local/cpanel/var/custombackup';
my $LOG_DIR     = '/usr/local/cpanel/logs/custombackup';
my $STATUS_FILE = "$VAR_DIR/status.json";
my $CONF_FILE   = "$VAR_DIR/custombackup.conf";
my $LOCK_FILE   = '/var/run/custombackup.lock';
my $BACKUP_DIR  = '/backupLocal';

# ── Acciones AJAX ──
my $action = $form{action} || '';

if ($action eq 'status') {
    print "Content-type: application/json\r\n\r\n";
    if (-f $STATUS_FILE) {
        open(my $fh, '<', $STATUS_FILE) or do { print '{}'; exit; };
        print do { local $/; <$fh> };
        close($fh);
    } else {
        my $free = get_free_space();
        print "{\"state\":\"idle\",\"message\":\"Sin actividad reciente\",\"free_space_gb\":$free,\"current_account\":\"\",\"timestamp\":\"\"}";
    }
    exit;
}

if ($action eq 'log') {
    print "Content-type: text/plain\r\n\r\n";
    my $today    = get_today();
    my $log_file = "$LOG_DIR/backup_$today.log";
    if (-f $log_file) {
        open(my $fh, '<', $log_file) or do { print "Error leyendo log"; exit; };
        my @lines = <$fh>;
        close($fh);
        my @tail = @lines > 60 ? @lines[-60..-1] : @lines;
        print join('', @tail);
    } else {
        print "Sin logs para hoy.";
    }
    exit;
}

if ($action eq 'run_now') {
    print "Content-type: application/json\r\n\r\n";
    if (is_running()) {
        print '{"ok":0,"error":"Ya hay un backup en ejecucion"}';
    } elsif (-x $SCRIPT) {
        system("nohup $SCRIPT > /dev/null 2>&1 &");
        print '{"ok":1}';
    } else {
        print "{\"ok\":0,\"error\":\"Script no encontrado: $SCRIPT\"}";
    }
    exit;
}

if ($action eq 'stop') {
    print "Content-type: application/json\r\n\r\n";
    if (-f $LOCK_FILE) {
        open(my $fh, '<', $LOCK_FILE) or do { print '{"ok":0,"error":"No se pudo leer PID"}'; exit; };
        my $pid = <$fh>; close($fh); chomp $pid;
        if ($pid && kill(15, $pid)) { print '{"ok":1}'; }
        else { print "{\"ok\":0,\"error\":\"No se pudo detener PID $pid\"}"; }
    } else {
        print '{"ok":0,"error":"No hay backup en ejecucion"}';
    }
    exit;
}

if ($action eq 'save_config') {
    print "Content-type: application/json\r\n\r\n";
    mkdir $VAR_DIR unless -d $VAR_DIR;
    eval {
        open(my $fh, '>', $CONF_FILE) or die "No se puede escribir: $!";
        print $fh "enabled = " . ($form{enabled} || '0') . "\n";
        print $fh "schedule_days = " . ($form{schedule_days} || 'Mon,Tue,Wed,Thu,Fri,Sat') . "\n";
        print $fh "schedule_hour = " . ($form{schedule_hour} || '2') . "\n";
        print $fh "buffer_gb = " . ($form{buffer_gb} || '10') . "\n";
        close($fh);
        update_cron(%form);
    };
    if ($@) { print "{\"ok\":0,\"error\":\"$@\"}"; }
    else     { print '{"ok":1}'; }
    exit;
}

# ── Cargar configuración ──
my %config = load_config();

# ── Estado actual ──
my $status    = get_status();
my $running   = is_running();
my $free_gb   = get_free_space();
my $accounts  = get_account_count();
my $log_tail  = get_log_tail(60);

my $status_label = $running                       ? '⚡ Ejecutando' :
                   ($status->{state} eq 'completed' ? '✅ Completado'  :
                   ($status->{state} eq 'error'      ? '❌ Error'       : '⏸ Inactivo'));

my $status_color = $running                       ? '#856404;background:#fff3cd' :
                   ($status->{state} eq 'completed' ? '#155724;background:#d4edda' :
                   ($status->{state} eq 'error'      ? '#721c24;background:#f8d7da' :
                                                       '#4a5568;background:#e2e8f0'));

my $enabled_checked = $config{enabled} ? 'checked' : '';
my $run_disabled    = $running ? 'disabled' : '';
my $stop_disabled   = $running ? '' : 'disabled';

$log_tail =~ s/&/&amp;/g;
$log_tail =~ s/</&lt;/g;
$log_tail =~ s/>/&gt;/g;

# ── Generar HTML ──
my $html_output;
open my $OUT, '>', \$html_output;
select $OUT;

print <<HTML;
<style>
:root{--primary:#1a6fc4;--border:#d1d5da;--bg:#f6f8fa;--muted:#586069}
*{box-sizing:border-box}
.cb-grid{display:grid;grid-template-columns:1fr 1fr;gap:20px;margin-bottom:20px}
.cb-card{background:#fff;border:1px solid var(--border);border-radius:8px;padding:20px}
.cb-card-full{grid-column:1/-1}
.cb-badge{display:inline-block;padding:6px 14px;border-radius:20px;font-weight:600;font-size:.85rem;margin-bottom:12px}
.cb-stat{display:flex;justify-content:space-between;margin-bottom:8px;font-size:.9rem}
.cb-stat b{font-weight:600}
.cb-label{display:block;font-size:.85rem;font-weight:600;margin-bottom:4px;color:var(--muted)}
.cb-input{width:100%;padding:8px 10px;border:1px solid var(--border);border-radius:6px;font-size:.9rem;margin-bottom:14px}
.cb-days{display:grid;grid-template-columns:repeat(7,1fr);gap:6px;margin-bottom:14px}
.cb-day{padding:6px 4px;border:1px solid var(--border);border-radius:6px;text-align:center;cursor:pointer;font-size:.78rem;background:#fff;transition:all .15s}
.cb-day.on{background:var(--primary);color:#fff;border-color:var(--primary)}
.cb-toggle{position:relative;display:inline-block;width:44px;height:24px}
.cb-toggle input{opacity:0;width:0;height:0}
.cb-slider{position:absolute;cursor:pointer;top:0;left:0;right:0;bottom:0;background:#ccc;border-radius:24px;transition:.3s}
.cb-slider:before{position:absolute;content:"";height:18px;width:18px;left:3px;bottom:3px;background:#fff;border-radius:50%;transition:.3s}
input:checked+.cb-slider{background:var(--primary)}
input:checked+.cb-slider:before{transform:translateX(20px)}
.cb-toggle-row{display:flex;align-items:center;gap:10px;margin-bottom:16px}
.cb-btn{padding:9px 18px;border:none;border-radius:6px;font-size:.9rem;font-weight:600;cursor:pointer;transition:opacity .15s}
.cb-btn:hover{opacity:.85}
.cb-btn:disabled{opacity:.5;cursor:not-allowed}
.cb-btn-green{background:#22863a;color:#fff}
.cb-btn-red{background:#cb2431;color:#fff}
.cb-btn-blue{background:var(--primary);color:#fff}
.cb-btn-row{display:flex;gap:10px;margin-top:8px}
.cb-log{background:#1e1e1e;color:#d4d4d4;font-family:'Courier New',monospace;font-size:.78rem;padding:16px;border-radius:6px;height:320px;overflow-y:auto;white-space:pre-wrap;line-height:1.5}
h3{font-size:1rem;margin:0 0 12px}
</style>

<div class="cb-grid">

  <!-- Estado actual -->
  <div class="cb-card">
    <h3>Estado actual</h3>
    <span class="cb-badge" id="cbBadge" style="color:$status_color">$status_label</span>
    <div class="cb-stat"><span>Espacio libre</span><b id="cbFree">${free_gb}GB</b></div>
    <div class="cb-stat"><span>Cuentas cPanel</span><b>$accounts</b></div>
    <div class="cb-stat"><span>Último mensaje</span><b id="cbMsg" style="font-size:.8rem;max-width:180px;text-align:right">$status->{message}</b></div>
    <div class="cb-stat"><span>Cuenta procesando</span><b id="cbAccount">$status->{current_account}</b></div>
    <div class="cb-stat"><span>Actualizado</span><b id="cbTime" style="font-size:.8rem">$status->{timestamp}</b></div>
    <div class="cb-btn-row">
      <button class="cb-btn cb-btn-green" id="cbRun" onclick="cbRunBackup()" $run_disabled>▶ Ejecutar ahora</button>
      <button class="cb-btn cb-btn-red" id="cbStop" onclick="cbStopBackup()" $stop_disabled>■ Detener</button>
    </div>
  </div>

  <!-- Configuración -->
  <div class="cb-card">
    <h3>Configuración</h3>
    <div class="cb-toggle-row">
      <label class="cb-toggle"><input type="checkbox" id="cbEnabled" $enabled_checked><span class="cb-slider"></span></label>
      <span style="font-size:.9rem;font-weight:600">Plugin activo</span>
    </div>
    <label class="cb-label">Días de backup</label>
    <div class="cb-days" id="cbDaysGrid">
      <div class="cb-day" data-day="Mon">Lun</div>
      <div class="cb-day" data-day="Tue">Mar</div>
      <div class="cb-day" data-day="Wed">Mié</div>
      <div class="cb-day" data-day="Thu">Jue</div>
      <div class="cb-day" data-day="Fri">Vie</div>
      <div class="cb-day" data-day="Sat">Sáb</div>
      <div class="cb-day" data-day="Sun">Dom</div>
    </div>
    <input type="hidden" id="cbDays" value="$config{schedule_days}">
    <label class="cb-label">Hora de inicio</label>
    <input class="cb-input" type="number" id="cbHour" value="$config{schedule_hour}" min="0" max="23">
    <label class="cb-label">Buffer mínimo (GB sobre tamaño de cuenta)</label>
    <input class="cb-input" type="number" id="cbBuffer" value="$config{buffer_gb}" min="5" max="50">
    <button class="cb-btn cb-btn-blue" onclick="cbSaveConfig()">💾 Guardar configuración</button>
  </div>

  <!-- Log -->
  <div class="cb-card cb-card-full">
    <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:12px">
      <h3 style="margin:0">📋 Log de hoy</h3>
      <button class="cb-btn cb-btn-blue" onclick="cbRefreshLog()" style="padding:5px 12px;font-size:.8rem">↻ Actualizar</button>
    </div>
    <div class="cb-log" id="cbLog">$log_tail</div>
  </div>

</div>

<script>
const CB_URL = window.location.href.split('?')[0];
const selectedDays = new Set('$config{schedule_days}'.split(',').filter(Boolean));

// Inicializar días
document.querySelectorAll('.cb-day').forEach(btn => {
    if (selectedDays.has(btn.dataset.day)) btn.classList.add('on');
    btn.addEventListener('click', () => {
        btn.classList.toggle('on');
        selectedDays.has(btn.dataset.day) ? selectedDays.delete(btn.dataset.day) : selectedDays.add(btn.dataset.day);
        document.getElementById('cbDays').value = [...selectedDays].join(',');
    });
});

async function cbSaveConfig() {
    const data = new URLSearchParams({
        action: 'save_config',
        enabled: document.getElementById('cbEnabled').checked ? '1' : '0',
        schedule_days: document.getElementById('cbDays').value,
        schedule_hour: document.getElementById('cbHour').value,
        buffer_gb: document.getElementById('cbBuffer').value,
    });
    const res = await fetch(CB_URL, { method: 'POST', body: data });
    const json = await res.json();
    alert(json.ok ? '✅ Configuración guardada' : '❌ Error: ' + json.error);
}

async function cbRunBackup() {
    if (!confirm('¿Iniciar backup ahora?')) return;
    const res = await fetch(CB_URL, { method: 'POST', body: new URLSearchParams({ action: 'run_now' }) });
    const json = await res.json();
    json.ok ? (alert('✅ Backup iniciado'), setTimeout(cbRefreshStatus, 2000)) : alert('❌ ' + json.error);
}

async function cbStopBackup() {
    if (!confirm('¿Detener el backup?')) return;
    const res = await fetch(CB_URL, { method: 'POST', body: new URLSearchParams({ action: 'stop' }) });
    const json = await res.json();
    alert(json.ok ? '⏹ Detenido' : '❌ ' + json.error);
    setTimeout(cbRefreshStatus, 1500);
}

async function cbRefreshStatus() {
    const res = await fetch(CB_URL + '?action=status');
    const d = await res.json();
    document.getElementById('cbMsg').textContent     = d.message || '';
    document.getElementById('cbAccount').textContent = d.current_account || '—';
    document.getElementById('cbTime').textContent    = d.timestamp || '';
    document.getElementById('cbFree').textContent    = (d.free_space_gb || 0) + 'GB';
    const running = ['running','compressing','waiting'].includes(d.state);
    const badge = document.getElementById('cbBadge');
    badge.textContent = running ? '⚡ Ejecutando' : d.state === 'completed' ? '✅ Completado' : d.state === 'error' ? '❌ Error' : '⏸ Inactivo';
    document.getElementById('cbRun').disabled  =  running;
    document.getElementById('cbStop').disabled = !running;
    if (running) cbRefreshLog();
}

async function cbRefreshLog() {
    const res = await fetch(CB_URL + '?action=log');
    const text = await res.text();
    const box = document.getElementById('cbLog');
    box.textContent = text;
    box.scrollTop = box.scrollHeight;
}

// Auto-refresh cada 10s
setInterval(cbRefreshStatus, 10000);
document.getElementById('cbLog').scrollTop = document.getElementById('cbLog').scrollHeight;
</script>
HTML

select STDOUT;

# ── Procesar con template de WHM ──
print "Content-type: text/html\r\n\r\n";
Cpanel::Template::process_template(
    'whostmgr',
    {
        'template_file'       => 'custombackup.tmpl',
        'custombackup_output' => $html_output,
    }
);

# =============================================================================
# FUNCIONES AUXILIARES
# =============================================================================

sub get_today {
    my @t = localtime;
    return sprintf('%04d-%02d-%02d', $t[5]+1900, $t[4]+1, $t[3]);
}

sub get_free_space {
    my $out = `df -BG /backupLocal 2>/dev/null`;
    return $1 if $out =~ /\s+(\d+)G\s+\d+%/;
    return 0;
}

sub get_account_count {
    my $dir = '/var/cpanel/users';
    return 0 unless -d $dir;
    opendir(my $dh, $dir) or return 0;
    my @users = grep { !/^\./ } readdir($dh);
    closedir($dh);
    return scalar @users;
}

sub get_log_tail {
    my ($lines) = @_;
    my $today    = get_today();
    my $log_file = "$LOG_DIR/backup_$today.log";
    return "Sin logs para hoy." unless -f $log_file;
    open(my $fh, '<', $log_file) or return "Error al leer log.";
    my @all  = <$fh>;
    close($fh);
    my @tail = @all > $lines ? @all[-$lines..-1] : @all;
    return join('', @tail);
}

sub load_config {
    my %defaults = (
        enabled       => 0,
        schedule_days => 'Mon,Tue,Wed,Thu,Fri,Sat',
        schedule_hour => 2,
        buffer_gb     => 10,
    );
    if (-f $CONF_FILE) {
        open(my $fh, '<', $CONF_FILE) or return %defaults;
        while (<$fh>) {
            chomp;
            next if /^\s*#/ || /^\s*$/;
            $defaults{$1} = $2 if /^(\w+)\s*=\s*(.*)$/;
        }
        close($fh);
    }
    return %defaults;
}

sub get_status {
    return { state => 'idle', message => 'Sin actividad reciente', current_account => '', timestamp => '' }
        unless -f $STATUS_FILE;
    open(my $fh, '<', $STATUS_FILE) or return {};
    my $json = do { local $/; <$fh> };
    close($fh);
    # Parse JSON simple sin módulo
    my %data;
    $data{state}           = $1 if $json =~ /"state"\s*:\s*"([^"]+)"/;
    $data{message}         = $1 if $json =~ /"message"\s*:\s*"([^"]+)"/;
    $data{current_account} = $1 if $json =~ /"current_account"\s*:\s*"([^"]*)"/;
    $data{timestamp}       = $1 if $json =~ /"timestamp"\s*:\s*"([^"]+)"/;
    $data{free_space_gb}   = $1 if $json =~ /"free_space_gb"\s*:\s*(\d+)/;
    return \%data;
}

sub is_running {
    return 0 unless -f $LOCK_FILE;
    open(my $fh, '<', $LOCK_FILE) or return 0;
    my $pid = <$fh>; close($fh); chomp $pid;
    return ($pid && kill(0, $pid)) ? 1 : 0;
}

sub update_cron {
    my (%cfg) = @_;
    my $cron = '/etc/cron.d/custombackup';
    unless ($cfg{enabled}) { unlink $cron if -f $cron; return; }
    my %day_map = (Sun=>0,Mon=>1,Tue=>2,Wed=>3,Thu=>4,Fri=>5,Sat=>6);
    my $days = join(',', map { $day_map{$_} // $_ } split(',', $cfg{schedule_days} || 'Mon,Tue,Wed,Thu,Fri,Sat'));
    my $hour = $cfg{schedule_hour} // 2;
    open(my $fh, '>', $cron) or return;
    print $fh "# WHM Custom Backup Plugin\n";
    print $fh "SHELL=/bin/bash\n";
    print $fh "PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin\n\n";
    print $fh "0 $hour * * $days root $SCRIPT >> $LOG_DIR/cron.log 2>&1\n";
    close($fh);
    chmod 0644, $cron;
}