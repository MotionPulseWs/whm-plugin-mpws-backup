# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A WHM/cPanel plugin that replaces WHM's native (random-order) backup compression with a size-ordered one: it compresses accounts smallest-to-largest and checks free disk space before compressing each account, pausing until WHM has uploaded enough to S3 to free space. WHM itself still owns the S3 upload, retention (4 days), and local cleanup — this plugin only controls the order/pacing of the local `pkgacct` compression step.

## Components and how they connect

- **`backup_manager.sh`** — the actual orchestrator, meant to run as root on the server (via cron or "Ejecutar ahora" from the UI). Lists cPanel accounts (`/var/cpanel/users`), sizes each one (home dir + MySQL data via `information_schema`), sorts smallest-to-largest, then for each account checks free space on `/backupLocal` and either compresses with `/scripts/pkgacct` or waits (polling every 30s, 2h max) for WHM to upload existing files to S3 and free space. Progress is written to `status.json`; a PID file at `/var/run/custombackup.lock` prevents concurrent runs and is what "Detener" (stop) kills.
- **`custombackup.pl`** — the WHM-side CGI (Perl), registered as a WHM AppConfig plugin (`/cgi/custombackup/index.cgi`) and rendered through cPanel's own template system using `custombackup.tmpl`. It only checks root ACLs, reads/writes `custombackup.conf`, reads `status.json`/the log file, and starts/stops `backup_manager.sh` — it does not itself do any backup work. It also owns cron: saving config from the UI regenerates `/etc/cron.d/custombackup` directly (`update_cron`).
- **`custombackup.conf.example`** — template for the runtime config at `/usr/local/cpanel/var/custombackup/custombackup.conf` (simple `key = value` lines, parsed by hand-rolled regex in `custombackup.pl`, not by any library).
- **`custombackup.tmpl`** — TT template wrapping the CGI's generated HTML in WHM's `master_templates/master.tmpl` chrome.
- **`install.sh` / `uninstall.sh`** — deploy/remove the plugin's files under `/usr/local/cpanel/...`, register/deregister it with WHM via `register_appconfig`, and manage the cron file and lock.

State is shared between the CGI and the shell script only through files on disk: `status.json` (written by `backup_manager.sh`, polled by the CGI's `?action=status`/`?action=log` endpoints every 10s from the browser) and the lock file (existence + PID liveness = "is it running").

## Known inconsistencies in this codebase (read before changing install/config logic)

- **`install.sh` expects a `scripts/` and `plugin/` subdirectory layout that does not exist in this repo.** It does `cp "$SCRIPT_DIR/scripts/backup_manager.sh" ...` and `cp "$SCRIPT_DIR/plugin/custombackup.pl" ...`, but `backup_manager.sh` and `custombackup.pl` sit flat at repo root (matches what `README.md`'s "Estructura del repositorio" section *describes*, not what actually exists). `.gitignore` also still references `conf/custombackup.conf`. Running `install.sh` as-is will fail at the `cp` step. Either restore the `scripts/`/`plugin/`/`conf/` subdirectories or update `install.sh`'s paths — don't assume one matches the other without checking.
- **`install.sh` never copies `custombackup.tmpl` anywhere**, so `Cpanel::Template::process_template` in `custombackup.pl` has nothing to resolve `template_file => 'custombackup.tmpl'` against unless it's placed in a location cPanel's template search path already covers. Verify where cPanel expects custom AppConfig templates before assuming this works post-install.
- **`buffer_gb` is configurable from the WHM UI and gets saved to `custombackup.conf`, but `backup_manager.sh` never reads that config file.** `BUFFER_GB` is hardcoded to `10` in the script itself, and the `CONF_FILE` variable it declares is otherwise unused. Changing the buffer in the UI currently has no effect on the running backup.
- **`index.php` is an orphaned early prototype, not part of the live plugin.** It's plain PHP (not wired into `install.sh`, not a `.cgi`), authenticates via `$_SERVER['REMOTE_USER']` instead of `Whostmgr::ACLS`, and shells out to `/root/backup_ordenado_whm.sh` / tails `/var/log/backup_ordenado.log` — paths that don't correspond to anything else in this repo (the real script lives at `/usr/local/cpanel/scripts/custombackup/backup_manager.sh` and logs to `/usr/local/cpanel/logs/custombackup/`). Don't treat it as the current UI entrypoint; `custombackup.pl` is.

## Working on this codebase

- No build step, package manager, or test suite exists. For a quick sanity check on changes:
  - `bash -n backup_manager.sh` / `bash -n install.sh` / `bash -n uninstall.sh` — syntax check.
  - `perl -c custombackup.pl` — syntax check (needs cPanel's Perl and `Cpanel::*`/`Whostmgr::*` modules on PATH, so this only fully succeeds on a real cPanel box; expect "Can't locate Cpanel/Form.pm" off-server).
- There is no local way to exercise `backup_manager.sh` end-to-end (it hard-depends on `/scripts/pkgacct`, `/var/cpanel/users`, and a live MySQL instance with cPanel's schema) — changes to it need to be validated on an actual cPanel/CloudLinux server.
- Server-side paths (`/usr/local/cpanel/...`, `/backupLocal`, `/var/run/custombackup.lock`) are hardcoded throughout rather than centralized in one config, including duplicated between `install.sh`, `uninstall.sh`, `backup_manager.sh`, and `custombackup.pl` — when relocating any of them, grep across all four files.
