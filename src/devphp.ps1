# PHP patches on the SSH servers: scan every host for its PHP packages and pending patches, patch the chosen hosts
# (always in a console window that shows the server first; the dev types the sudo password there if needed), set up
# unattended-upgrades so security patches arrive by themselves every hour, and tell the team via a Discord webhook.
# The logic part needs neither devlib.ps1 nor the GUI (the scan runspaces dot-source only this file and devssh.ps1).
# Only apt-based hosts; Forge servers are skipped; only installed phpX.Y packages are upgraded (never another series).
# The webhook is a secret: it lives in php.psd1 in the user folder and on the servers in a root-only file, never in
# the repo and never on a command line.

# ======================= remote scripts (bash) =======================

# Read-only, apart from refreshing the apt package lists when sudo works without a password. One key=value per line.
$script:PhpProbe = @'
export LC_ALL=C
echo "user=$(id -un)"
. /etc/os-release 2>/dev/null && echo "os=$PRETTY_NAME"
if command -v apt-get >/dev/null 2>&1; then pm=apt; elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then pm=rpm; else pm=none; fi
echo "pm=$pm"
if [ -d /home/forge ] || id forge >/dev/null 2>&1; then echo "forge=1"; fi
if sudo -n true 2>/dev/null; then echo "sudo=1"; sudo=1; else echo "sudo=0"; sudo=0; fi
command -v php >/dev/null 2>&1 && echo "php=$(php -r 'echo PHP_VERSION;' 2>/dev/null)"
command -v docker >/dev/null 2>&1 && echo "docker=1"
[ -f /var/run/reboot-required ] && echo "reboot=1"
[ -f /etc/apt/apt.conf.d/52devmenu-php ] && echo "auto=1"
[ "$pm" = apt ] || exit 0
grep -rhs '^[^#]*\(ondrej/php\|packages.sury.org/php\)' /etc/apt/sources.list /etc/apt/sources.list.d/ | grep -q . && echo "ppa=1"
if [ "$sudo" = 1 ]; then timeout 120 sudo -n apt-get -qq -o DPkg::Lock::Timeout=30 update >/dev/null 2>&1 || echo "listsfail=1"; fi
lists=$(ls -t /var/lib/apt/lists/*_Packages 2>/dev/null | head -1)
[ -n "$lists" ] && echo "lists=$(stat -c %Y "$lists")"
dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' 'php*' 'libapache2-mod-php*' 2>/dev/null | awk '$1=="ii"{print "pkg="$2" "$3}'
apt list --upgradable 2>/dev/null | awk -F'[/ ]' '/^(php|libapache2-mod-php)/{print "upg="$1" "$3}'
apt-mark showhold 2>/dev/null | awk '/^(php|libapache2-mod-php)/{print "held="$1}'
systemctl list-units --type=service --all --no-legend --plain 'php*-fpm*' 2>/dev/null | awk '{print "fpm="$1}'
# A series that no repository offers any more (e.g. the PPA was switched off by an OS upgrade) never gets patches.
for c in $(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 'php*-common' 2>/dev/null | awk '$1=="ii" && $2 ~ /^php[0-9]+\.[0-9]+-common$/{print $2}'); do
  [ -z "$(apt-cache madison "$c" 2>/dev/null)" ] && { v=${c#php}; echo "nosrc=${v%-common}"; }
done
'@

# Prefix of the root scripts: re-runs the script detached (setsid, output to a root-only log) and follows the log,
# so a dropped ssh connection or a closed console window never kills apt/dpkg halfway. Exit code = the script's.
$script:PhpDetach = @'
if [ -z "$DEVMENU_DETACHED" ]; then
  log=/var/log/devmenu-php.log
  : > "$log"; chmod 600 "$log"
  if [ -n "$BASH_EXECUTION_STRING" ]; then set -- -c "$BASH_EXECUTION_STRING"; else set -- "$0"; fi
  DEVMENU_DETACHED=1 setsid bash "$@" </dev/null >>"$log" 2>&1 &
  pid=$!
  tail -n +1 -f --pid=$pid "$log" 2>/dev/null
  wait $pid; exit $?
fi

'@

# Runs as root. Upgrades only what is installed and versioned: phpX.Y, phpX.Y-*, libapache2-mod-phpX.Y and
# php-common. Unversioned packages (php, php-fpm, php-curl, ...) are metapackages for the PPA's newest series: they
# are pinned to their installed version (pkg=version), else apt upgrades them along with php-common and installs the
# new series. A dry run must show no new PHP series, else it stops before changing anything.
# Exit 0 = patched, 3 = nothing to do, else failed.
$script:PhpPatch = @'
set -o pipefail
# NEEDRESTART_SUSPEND: needrestart's apt hook must not restart random services (it once restarted nginx together
# with systemd-networkd, and nginx failed to resolve its upstream). Only PHP is restarted here, on purpose.
export LC_ALL=C DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1
web_re='^(nginx|apache2|httpd|caddy|openresty|lsws|lshttpd|php[0-9.]*-fpm)\.service$'
web_before=$(systemctl list-units --type=service --state=active --no-legend --plain | awk '{print $1}' | grep -E "$web_re")
apt_opts=(-y -q -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef)
before=$(php -r 'echo PHP_VERSION;' 2>/dev/null)
echo "== apt-get update"
apt-get -q -o DPkg::Lock::Timeout=300 update || { echo "apt-get update mislukt"; exit 1; }
mapfile -t held < <(apt-mark showhold)
mapfile -t inst < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 'php*' 'libapache2-mod-php*' 2>/dev/null | awk '$1=="ii"{print $2}')
is_held() { local h; for h in "${held[@]}"; do [ "$h" = "$1" ] && return 0; done; return 1; }
sel=(); keep=(); series=" "
for p in "${inst[@]}"; do
  if [[ $p =~ ^(php|libapache2-mod-php)([0-9]+\.[0-9]+)(-|$) ]]; then series+="${BASH_REMATCH[2]} "
  elif [ "$p" != php-common ]; then keep+=("$p=$(dpkg-query -W -f='${Version}' "$p")"); continue; fi
  is_held "$p" && { echo "overgeslagen (hold): $p"; continue; }
  sel+=("$p")
done
[ ${#sel[@]} -eq 0 ] && { echo "Geen PHP-pakketten gevonden."; exit 3; }
sim=$(apt-get -s install --only-upgrade "${sel[@]}" "${keep[@]}" 2>&1) || { echo "$sim"; echo "Proefdraai mislukt."; exit 1; }
# New installs ("Inst pkg (" without [old version]) of another PHP series: stop.
bad=$(printf '%s\n' "$sim" | awk '/^Inst (php|libapache2-mod-php)[0-9]+\.[0-9]+[^ ]* \(/{print $2}' | while read -r n; do
  [[ $n =~ ^(php|libapache2-mod-php)([0-9]+\.[0-9]+) ]] && [[ $series != *" ${BASH_REMATCH[2]} "* ]] && echo "$n"; done)
[ -n "$bad" ] && { echo "Gestopt: dit zou een nieuwe PHP-versie installeren:"; echo "$bad"; exit 1; }
grep -q '^Remv ' <<<"$sim" && { grep '^Remv ' <<<"$sim"; echo "Gestopt: dit zou pakketten verwijderen."; exit 1; }
todo=$(grep -c '^Inst ' <<<"$sim")
[ "$todo" -eq 0 ] && { echo "Alles is al actueel."; exit 3; }
echo "== bijwerken: ${sel[*]}"
apt-get "${apt_opts[@]}" install --only-upgrade "${sel[@]}" "${keep[@]}" || { echo "apt-get install mislukt"; exit 1; }
rc=0
# Only the PHP-FPM versions that ran before; apache2 only with mod_php and a valid config.
for u in $(grep -E '^php[0-9.]*-fpm\.service$' <<<"$web_before"); do
  echo "== herstart $u"; systemctl restart "$u" || { echo "!! herstart van $u mislukt"; rc=1; }
done
if grep -qx 'apache2.service' <<<"$web_before" && dpkg-query -W -f='${db:Status-Abbrev}\n' 'libapache2-mod-php*' 2>/dev/null | grep -q '^ii'; then
  if apache2ctl -t >/dev/null 2>&1; then echo "== herstart apache2"; systemctl restart apache2 || { echo "!! herstart van apache2 mislukt"; rc=1; }
  else echo "!! apache2-config ongeldig: apache2 niet herstart (draait nog met de oude PHP-module)"; fi
fi
# Safety net: every web service that ran before must run now.
for u in $web_before; do
  systemctl is-active --quiet "$u" && continue
  echo "!! $u draait niet meer: opnieuw starten"; systemctl start "$u" || true; sleep 2
  if systemctl is-active --quiet "$u"; then echo "   $u draait weer"
  else echo "!! $u draait NIET: kijk direct (journalctl -u $u)"; journalctl -u "$u" -n 5 --no-pager 2>/dev/null | sed 's/^/   /'; rc=1; fi
done
echo "== webdiensten: $(for u in $web_before; do printf '%s=%s ' "${u%.service}" "$(systemctl is-active "$u")"; done)"
if command -v needrestart >/dev/null; then
  old=$(needrestart -r l -b 2>/dev/null | awk -F': ' '/^NEEDRESTART-SVC/{print $2}' | tr '\n' ' ')
  [ -n "$old" ] && echo "Let op: deze diensten gebruiken nog oude libraries (niet automatisch herstart): $old"
fi
if [ -f /var/lib/devmenu/php-versions ]; then
  dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' 'php*' 'libapache2-mod-php*' 2>/dev/null | awk '$1=="ii"{print $2" "$3}' | sort > /var/lib/devmenu/php-versions
fi
echo "RESULT before=$before after=$(php -r 'echo PHP_VERSION;' 2>/dev/null)"
exit $rc
'@

# Runs as root from a file in the user's home (it carries the webhook, so it never goes on a command line).
# __HOOK__ is replaced by the webhook URL ('' keeps the webhook already on the server).
$script:PhpSetup = @'
[ -f "$0" ] && rm -f -- "$0"   # the uploaded copy (bash keeps reading it from the open file)
set -e
export LC_ALL=C DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1
echo "== unattended-upgrades en needrestart installeren"
apt-get -q -o DPkg::Lock::Timeout=300 update
apt-get -y -q -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef install unattended-upgrades needrestart curl

echo "== /etc/apt/apt.conf.d/52devmenu-php"
cat > /etc/apt/apt.conf.d/52devmenu-php <<'EOF'
// devmenu: security patches every hour, including the PHP PPA (ondrej / sury). No automatic reboot.
APT::Periodic::Update-Package-Lists "always";
APT::Periodic::Unattended-Upgrade "always";
Unattended-Upgrade::Origins-Pattern {
        "origin=LP-PPA-ondrej-php";
        "origin=deb.sury.org";
};
// Unversioned PHP packages are metapackages for the PPA's newest series: never upgrade them automatically
// (that would install a new PHP version). phpX.Y-* and php-common still get their patches.
Unattended-Upgrade::Package-Blacklist {
        "^php$";
        "^php-(?!common$)";
        "^libapache2-mod-php$";
};
Unattended-Upgrade::Automatic-Reboot "false";
EOF

# needrestart only lists: a blanket restart once took nginx down. php-fpm restarts itself when its package updates.
echo "== needrestart: alleen melden, niets automatisch herstarten"
mkdir -p /etc/needrestart/conf.d
echo "\$nrconf{restart} = 'l';" > /etc/needrestart/conf.d/devmenu.conf

echo "== apt-timers elk uur"
for t in apt-daily apt-daily-upgrade; do
  mkdir -p /etc/systemd/system/$t.timer.d
  printf '[Timer]\nOnCalendar=\nOnCalendar=hourly\nRandomizedDelaySec=5m\n' > /etc/systemd/system/$t.timer.d/devmenu.conf
done

echo "== Discord-melding na elke automatische update"
mkdir -p /etc/devmenu /var/lib/devmenu
if [ -n '__HOOK__' ]; then install -m 600 /dev/null /etc/devmenu/discord-webhook; printf '%s' '__HOOK__' > /etc/devmenu/discord-webhook; fi
cat > /usr/local/sbin/devmenu-php-notify <<'EOF'
#!/bin/bash
# devmenu: posts the PHP packages that unattended-upgrades changed to Discord.
hook=$(cat /etc/devmenu/discord-webhook 2>/dev/null)
state=/var/lib/devmenu/php-versions
now=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' 'php*' 'libapache2-mod-php*' 2>/dev/null | awk '$1=="ii"{print $2" "$3}' | sort)
old=$(cat "$state" 2>/dev/null)
printf '%s\n' "$now" > "$state"
[ -z "$hook" ] || [ -z "$old" ] || [ "$now" = "$old" ] && exit 0
changes=$(diff <(printf '%s\n' "$old") <(printf '%s\n' "$now") | awk '/^>/{print $2" "$3}' | head -25)
[ -z "$changes" ] && exit 0
php=$(php -r 'echo PHP_VERSION;' 2>/dev/null)
text=$(printf '**%s**: PHP automatisch bijgewerkt%s\n```\n%s\n```' "$(hostname)" "${php:+ naar $php}" "$changes")
body=$(printf '%s' "$text" | sed 's/\\/\\\\/g; s/"/\\"/g' | awk 'BEGIN{ORS="\\n"}1')
printf 'url = "%s"\n' "$hook" | curl -fsS -m 15 -K - -H 'Content-Type: application/json' -d "{\"username\":\"devmenu\",\"content\":\"$body\"}" >/dev/null
exit 0
EOF
chmod 755 /usr/local/sbin/devmenu-php-notify
mkdir -p /etc/systemd/system/apt-daily-upgrade.service.d
printf '[Service]\nExecStartPost=-/usr/local/sbin/devmenu-php-notify\n' > /etc/systemd/system/apt-daily-upgrade.service.d/devmenu-notify.conf
/usr/local/sbin/devmenu-php-notify

systemctl daemon-reload
systemctl enable --now unattended-upgrades >/dev/null 2>&1 || true
systemctl restart apt-daily.timer apt-daily-upgrade.timer
echo "== klaar: PHP-patches komen voortaan elk uur automatisch binnen"
'@

# ======================= ssh =======================

# bash -c "$(echo <base64> | base64 -d)": the script travels without CRLF or quoting trouble.
function Get-DevPhpBash([string]$Script) {
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Script -replace "`r`n", "`n")))
    "bash -c `"`$(echo $b64 | base64 -d)`""
}

# Remote command for one run. Mode plain (as the login user), sudo (sudo -n, background) or tty (sudo with a
# password prompt in a console window, which waits for Enter at the end so the dev can read the output).
# $Command is a bash command line (Get-DevPhpBash, or `bash <file>`); $Cleanup runs as the user afterwards.
# $Banner (tty): a header with the server the window works on, plus the window title.
function Get-DevPhpRemote([string]$Command, [ValidateSet('plain', 'sudo', 'tty')][string]$Mode, [string]$Cleanup, [string]$Banner) {
    $clean = if ($Cleanup) { "$Cleanup`n" } else { '' }
    switch ($Mode) {
        'plain' { $Command }
        'sudo'  { Get-DevPhpBash "sudo -n $Command`nrc=`$?`n${clean}exit `$rc" }
        'tty'   {
            $head = ''
            if ($Banner) {
                $b = $Banner -replace "['\\]", ''
                $head = "printf '\033]0;%s\007' '$b'`n" + 'line=$(printf "%.0s=" $(seq 1 64))' + "`necho `"`$line`"`necho ' $b'`n" +
                        'echo " Verbinding: $(id -un)@$(hostname) ($(hostname -I 2>/dev/null | awk ''{print $1}''))"' + "`n" +
                        'echo " PHP nu:     $(php -r ''echo PHP_VERSION;'' 2>/dev/null)"' + "`necho `"`$line`"`necho`n"
            }
            $s = "${head}sudo $Command`nrc=`$?`n$clean" + 'echo; if [ $rc -eq 0 ] || [ $rc -eq 3 ]; then echo "Klaar."; else echo "Mislukt (exitcode $rc)."; fi' +
                 "`nread -rp 'Druk op Enter om dit venster te sluiten. ' _ </dev/tty`nexit `$rc"
            Get-DevPhpBash $s
        }
    }
}

# Program and leading arguments for ssh on the chosen side (Windows OpenSSH or ssh inside WSL).
function Get-DevPhpSshExe([string]$Target, [string]$Distro) {
    if ($Target -eq 'wsl') { return 'wsl.exe', @(@(Get-DevWslArgs $Distro) + '-e', 'ssh') }
    $exe = (Get-Command ssh.exe -ErrorAction SilentlyContinue).Source
    if (-not $exe) { $exe = Join-Path $env:WINDIR 'System32\OpenSSH\ssh.exe' }
    $exe, @()
}

# ProcessStartInfo for ssh to $Alias with $SshArgs (an alias may not look like an option).
function New-DevPhpPsi([string]$Alias, [string]$Target, [string]$Distro, [string[]]$Before, [string[]]$After) {
    if ($Alias -notmatch '^[A-Za-z0-9._][A-Za-z0-9._@-]*$') { throw "Ongeldige hostnaam '$Alias'." }
    $exe, $pre = Get-DevPhpSshExe $Target $Distro
    $psi = [Diagnostics.ProcessStartInfo]::new($exe)
    foreach ($a in @($pre) + @($Before) + $Alias + @($After)) { $psi.ArgumentList.Add($a) }
    $psi
}

# Non-interactive ssh (BatchMode: a missing key or unknown host key fails fast instead of prompting).
# $InputText goes to stdin with LF line ends. Returns @{ Code; Out; Err } (Code -1 = timeout).
# -AcceptNewKey: trust an unknown host key on first contact (accept-new: a changed key is still refused).
function Invoke-DevPhpSsh([string]$Alias, [string]$Remote, [string]$Target, [string]$Distro, [string]$InputText, [int]$TimeoutSec = 180, [switch]$AcceptNewKey) {
    $opts = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', '-o', 'ServerAliveInterval=15') + @(if ($AcceptNewKey) { '-o', 'StrictHostKeyChecking=accept-new' })
    $psi = New-DevPhpPsi $Alias $Target $Distro $opts $Remote
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $psi.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    $p = [Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
    if ($InputText) { $p.StandardInput.Write(($InputText -replace "`r`n", "`n")) }
    $p.StandardInput.Close()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill($true) } catch {}; return @{ Code = -1; Out = ''; Err = "Geen antwoord binnen $TimeoutSec s" } }
    $p.WaitForExit()
    @{ Code = $p.ExitCode; Out = $out.Result; Err = $err.Result }
}

# Visible console window with ssh -t (the dev types the sudo password there). Returns the Process: HasExited and
# ExitCode (= the remote exit code, 255 = ssh error) tell how it went.
function Start-DevPhpConsole([string]$Alias, [string]$Remote, [string]$Target, [string]$Distro) {
    $psi = New-DevPhpPsi $Alias $Target $Distro '-t' $Remote
    $psi.UseShellExecute = $true   # own console window
    [Diagnostics.Process]::Start($psi)
}

# ======================= scan =======================

# Last day of security support per PHP series (php.net/supported-versions). Older series are always EOL.
$script:PhpEol = @{ '8.0' = '2023-11-26'; '8.1' = '2025-12-31'; '8.2' = '2026-12-31'; '8.3' = '2027-12-31'; '8.4' = '2028-12-31'; '8.5' = '2029-12-31' }

function Test-DevPhpEol([string]$Series, [datetime]$Today = (Get-Date)) {
    if ($Series -notmatch '^(\d+)\.(\d+)$') { return $false }
    if ([int]$Matches[1] -lt 8) { return $true }
    $end = $script:PhpEol[$Series]
    if ($end) { return $Today.Date -gt [datetime]$end }
    $false   # newer than the table: supported
}

# Upstream version from a Debian version: "1:8.2.29-1+ubuntu22.04.1+deb.sury.org+1" -> 8.2.29.
function Get-DevPhpUpstream([string]$Version) { if ($Version -match '^(?:\d+:)?(\d+\.\d+\.\d+)') { $Matches[1] } }

# Probe output (plus ssh exit code and stderr) -> a host result. State: ok | patch | nosource | down | forge |
# nophp | container | unsupported (nosource: a PHP series that no repository offers, so it never gets patches). Series/Eol per installed phpX.Y; Patch = the newest patch version on offer.
function ConvertFrom-DevPhpProbe([string]$Alias, [string]$Text, [int]$Code, [string]$Err) {
    $r = [ordered]@{ Alias = $Alias; State = 'down'; Error = $null; User = $null; Os = $null; Pm = $null; Forge = $false; Sudo = $false
                     Php = $null; Docker = $false; Reboot = $false; Auto = $false; Ppa = $false; ListsFail = $false; Lists = $null; HostKey = $false
                     Pkgs = @(); Upg = @(); Held = @(); Fpm = @(); NoSource = @(); Series = @(); Eol = @(); Patch = $null; Time = Get-Date }
    $pkgs = [Collections.Generic.List[object]]::new(); $upg = [Collections.Generic.List[object]]::new()
    foreach ($line in "$Text" -split "\r?\n") {
        if ($line -notmatch '^([a-z]+)=(.*)$') { continue }
        $k = $Matches[1]; $v = $Matches[2].Trim()
        switch ($k) {
            'pkg'  { $n, $ver = $v -split ' ', 2; $pkgs.Add(@{ Name = $n; Version = $ver }) }
            'upg'  { $n, $ver = $v -split ' ', 2; $upg.Add(@{ Name = $n; Version = $ver }) }
            'held' { $r.Held += $v }
            'fpm'  { $r.Fpm += $v }
            'nosrc' { $r.NoSource += $v }
            'user' { $r.User = $v }
            'os'   { $r.Os = $v }
            'pm'   { $r.Pm = $v }
            'php'  { $r.Php = $v }
            'lists' { $r.Lists = [DateTimeOffset]::FromUnixTimeSeconds([long]$v).LocalDateTime }
            'forge' { $r.Forge = $true }
            'sudo'  { $r.Sudo = $v -eq '1' }
            'docker' { $r.Docker = $true }
            'reboot' { $r.Reboot = $true }
            'auto'  { $r.Auto = $true }
            'ppa'   { $r.Ppa = $true }
            'listsfail' { $r.ListsFail = $true }
        }
    }
    $r.Pkgs = @($pkgs)
    # Only what PhpPatch upgrades: versioned packages and php-common, not held (metapackages stay pinned).
    $r.Upg = @($upg | Where-Object { $_.Name -match '^(php|libapache2-mod-php)\d+\.\d+(-|$)|^php-common$' -and $r.Held -notcontains $_.Name })
    if (-not $r.Pm) {
        $msg = ("$Err" -split "\r?\n" | Where-Object { $_.Trim() } | Select-Object -Last 1)
        $r.Error = switch -Regex ("$Err") {
            'Host key verification failed' { $r.HostKey = $true; 'Host key nog onbekend (rechtsklik: host key vertrouwen)'; break }
            'Permission denied' { 'Geen toegang (sleutel of gebruiker klopt niet)'; break }
            'Could not resolve' { 'Hostnaam onbekend'; break }
            'timed out|Geen antwoord' { 'Geen verbinding (time-out)'; break }
            default { if ($msg) { $msg } else { "ssh mislukt (code $Code)" } }
        }
        return $r
    }
    $r.Series = @($r.Pkgs | ForEach-Object { if ($_.Name -match '^php(\d+\.\d+)-') { $Matches[1] } } | Sort-Object -Unique)
    $r.Eol = @($r.Series | Where-Object { Test-DevPhpEol $_ })
    $r.Patch = $r.Upg | Where-Object { $_.Name -match '^php\d+\.\d+-' } | ForEach-Object { Get-DevPhpUpstream $_.Version } |
               Sort-Object { [version]$_ } -Descending | Select-Object -First 1
    $r.State = if ($r.Forge) { 'forge' }
               elseif ($r.Pm -ne 'apt') { if ($r.Php) { 'unsupported' } elseif ($r.Docker) { 'container' } else { 'nophp' } }
               elseif (-not $r.Pkgs.Count) { if ($r.Php) { 'unsupported' } elseif ($r.Docker) { 'container' } else { 'nophp' } }
               elseif ($r.Upg.Count) { 'patch' } elseif ($r.NoSource.Count) { 'nosource' } else { 'ok' }
    $r
}

# Scan one host (read-only). Returns the parsed result.
function Invoke-DevPhpProbe([string]$Alias, [string]$Target, [string]$Distro, [switch]$AcceptNewKey) {
    $res = Invoke-DevPhpSsh $Alias (Get-DevPhpRemote (Get-DevPhpBash $script:PhpProbe) plain) $Target $Distro -TimeoutSec 180 -AcceptNewKey:$AcceptNewKey
    ConvertFrom-DevPhpProbe $Alias $res.Out $res.Code $res.Err
}

# Whether a host can be patched or set up: reachable, apt, PHP packages on the host, no Forge.
function Test-DevPhpActionable($R) { $R -and $R.State -in 'ok', 'patch', 'nosource' }

# Current PHP version(s) for display: "8.2.28" or "8.1.31, 8.3.14".
function Format-DevPhpVersions($R) {
    $v = @($R.Series | ForEach-Object {
        $s = $_; $p = $R.Pkgs | Where-Object { $_.Name -match "^php$([regex]::Escape($s))-(cli|common|fpm)$" } | Select-Object -First 1
        if ($p) { Get-DevPhpUpstream $p.Version } else { $s }
    })
    if ($v.Count) { $v -join ', ' } elseif ($R.Php) { $R.Php }
}

# Patch order: test first, production last (no waiting in between).
function Get-DevPhpOrder([string]$Env) { switch ($Env) { 'dev' { 0 } 'other' { 1 } 'acc' { 2 } default { 3 } } }

# ======================= settings and Discord =======================

function Get-DevPhpSettingsPath { Join-Path $script:StateDir 'php.psd1' }

function Get-DevPhpSettings([string]$Path = (Get-DevPhpSettingsPath)) {
    $s = @{}; if (Test-Path $Path) { try { $s = Import-PowerShellDataFile $Path } catch {} }
    @{ DiscordWebhook = "$($s.DiscordWebhook)".Trim() }
}

function Test-DevPhpWebhook([string]$Url) { $Url -match '^https://(discord|discordapp)\.com/api/webhooks/\d+/[A-Za-z0-9_-]+$' }

function Save-DevPhpSettings([hashtable]$Settings, [string]$Path = (Get-DevPhpSettingsPath)) {
    $hook = "$($Settings.DiscordWebhook)".Trim()
    if ($hook -and -not (Test-DevPhpWebhook $hook)) { return 'Dit is geen Discord-webhook (https://discord.com/api/webhooks/...).' }
    $text = "# Devmenu PHP patches. DiscordWebhook: where patch notices go (keep this file private).`n@{`n    DiscordWebhook = '$hook'`n}`n"
    [IO.File]::WriteAllText($Path, $text, [Text.UTF8Encoding]::new($false))
    $null
}

# POST to the webhook; returns an error message or $null. Never throws: a notice must not break a patch run.
function Send-DevPhpNotice([string]$Text, [string]$Webhook) {
    if (-not (Test-DevPhpWebhook $Webhook)) { return 'Geen Discord-webhook ingesteld.' }
    if ($Text.Length -gt 1900) { $Text = $Text.Substring(0, 1900) + '...' }
    try {
        $body = @{ username = 'devmenu'; content = $Text } | ConvertTo-Json -Compress
        Invoke-RestMethod -Uri $Webhook -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 15 | Out-Null
        $null
    } catch { "Discord-melding mislukt: $($_.Exception.Message)" }
}

# Notice text for a finished job. $Before/$After: scan results before and after.
function Format-DevPhpNotice([string]$Kind, [string]$Alias, [string]$EnvLabel, [int]$Code, $Before, $After) {
    $who = "$env:USERNAME"
    if ($Kind -eq 'setup') {
        if ($Code -eq 0) { return ":gear: **$Alias** ($EnvLabel): automatische PHP-patches ingesteld (elk uur) door $who." }
        return ":x: **$Alias** ($EnvLabel): automatische PHP-patches instellen mislukt (code $Code), door $who."
    }
    $old = Format-DevPhpVersions $Before; $new = Format-DevPhpVersions $After
    switch ($Code) {
        0 { ":white_check_mark: **$Alias** ($EnvLabel): PHP gepatcht $(if ($old -and $new -and $old -ne $new) { "$old $([char]0x2192) $new" } elseif ($new) { "($new)" }) door $who." }
        3 { $null }   # nothing to do: no notice
        default { ":x: **$Alias** ($EnvLabel): PHP-patch mislukt (code $Code), door $who. Kijk even mee." }
    }
}

# Log line in logs\php.log (multi-line output indented).
function Write-DevPhpLog([string]$Text) {
    $dir = [IO.Directory]::CreateDirectory((Join-Path $script:StateDir 'logs')).FullName
    $out = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] " + (("$Text" -replace "\r", '') -replace "`n", "`n    ")
    [IO.File]::AppendAllText((Join-Path $dir 'php.log'), "$out`n", [Text.UTF8Encoding]::new($false))
}

# Job runners (background runspace for sudo -n hosts). Return @{ Code; Out }.
function Invoke-DevPhpJob([string]$Kind, [string]$Alias, [string]$Target, [string]$Distro, [string]$Webhook) {
    if ($Kind -eq 'patch') {
        $r = Invoke-DevPhpSsh $Alias (Get-DevPhpRemote (Get-DevPhpBash ($script:PhpDetach + $script:PhpPatch)) sudo) $Target $Distro -TimeoutSec 2400
        return @{ Code = $r.Code; Out = "$($r.Out)$($r.Err)" }
    }
    $up = Send-DevPhpSetupFile $Alias $Target $Distro $Webhook
    if ($up.Code -ne 0) { return @{ Code = $up.Code; Out = "Uploaden mislukt: $($up.Err)" } }
    $r = Invoke-DevPhpSsh $Alias (Get-DevPhpRemote 'bash ~/.devmenu-php/setup.sh' sudo -Cleanup 'rm -f ~/.devmenu-php/setup.sh') $Target $Distro -TimeoutSec 2400
    @{ Code = $r.Code; Out = "$($r.Out)$($r.Err)" }
}

# The setup script (with the webhook) to ~/.devmenu-php/setup.sh, mode 600, via stdin.
function Send-DevPhpSetupFile([string]$Alias, [string]$Target, [string]$Distro, [string]$Webhook) {
    $hook = if (Test-DevPhpWebhook $Webhook) { $Webhook } else { '' }
    Invoke-DevPhpSsh $Alias 'umask 077 && mkdir -p ~/.devmenu-php && cat > ~/.devmenu-php/setup.sh' $Target $Distro -InputText ($script:PhpDetach + $script:PhpSetup.Replace('__HOOK__', $hook)) -TimeoutSec 60
}

# ======================= dialog =======================
# Needs devgui.ps1 (Km* helpers, $script:Pal/Zoom/Tips), deveditor.ps1 (New-KmTextField) and devssh.ps1.

# Chip text and colour token per state.
$script:PhpLook = @{
    ok = @('Actueel', 'success'); patch = @('Patch', 'warning'); nosource = @('Geen updatebron', 'danger'); down = @('Onbereikbaar', 'text-muted')
    forge = @('Forge, overgeslagen', 'text-muted'); nophp = @('Geen PHP', 'text-muted'); container = @('PHP in container', 'info')
    unsupported = @('Niet ondersteund', 'text-muted'); scan = @('Scannen...', 'info'); queued = @('In de wachtrij', 'info'); busy = @('Bezig...', 'accent')
}

# Second line of a row: what the scan found.
function Format-DevPhpDetail($R) {
    if (-not $R) { return 'Nog niet gescand' }
    if ($R.State -eq 'down') { return $R.Error }
    $parts = [Collections.Generic.List[string]]::new()
    $v = Format-DevPhpVersions $R
    if ($v) { $parts.Add("PHP $v$(if ($R.Patch) { " $([char]0x2192) $($R.Patch)" })") }
    if ($R.NoSource.Count) { $parts.Add("geen updates voor PHP $($R.NoSource -join ', ') (PPA uit?)") }
    if ($R.Eol.Count) { $parts.Add("EOL: $($R.Eol -join ', ')") }
    if ($R.State -in 'ok', 'patch', 'nosource') {
        $parts.Add($(if ($R.Sudo) { 'sudo zonder wachtwoord' } else { 'sudo-wachtwoord nodig' }))
        $parts.Add($(if ($R.Auto) { 'automatisch: aan' } else { 'automatisch: uit' }))
    }
    if ($R.Held.Count) { $parts.Add("hold: $($R.Held -join ', ')") }
    if ($R.Reboot) { $parts.Add('reboot nodig') }
    if ($R.Os) { $parts.Add($R.Os) }
    $parts -join "  $([char]0xB7)  "
}

# Discord webhook setting. Returns nothing; saves on OK.
function Show-DevPhpWebhookDialog($owner) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $W = & $sz 560; $H = & $sz 250; $pad = & $sz 24
    $dlg = New-KmDialog $W $H
    $dlg.Controls.Add((New-KmLabel 'Discord-melding' $pad (& $sz 18) 12 'text' 'Bold'))
    $info = New-KmLabel "Na elke patch of automatische update krijgt het team een bericht. De webhook blijft op deze pc (php.psd1)`nen op de servers in een bestand dat alleen root kan lezen." ($pad + 2) (& $sz 50) 8.5 'text-muted'
    $dlg.Controls.Add($info)
    $tb = New-KmTextField $pad (& $sz 104) ($W - 2 * $pad) (& $sz 36)
    $tb.PlaceholderText = 'https://discord.com/api/webhooks/...'
    $tb.Text = (Get-DevPhpSettings).DiscordWebhook
    $msg = New-KmLabel '' ($pad + 2) (& $sz 148) 8.5 'text-muted'
    $dlg.Controls.AddRange(@($tb.Parent, $msg))
    $setMsg = { param($text, $tok) $msg.Text = $text; $msg.ForeColor = $script:Pal[$tok] }
    $save = New-KmButton 'Opslaan' '' 'primary' {
        $err = Save-DevPhpSettings @{ DiscordWebhook = $tb.Text }
        if ($err) { & $setMsg $err 'danger-ink' } else { $dlg.Close() }
    }
    $test = New-KmButton 'Testbericht' '' 'secondary' {
        if (-not (Test-DevPhpWebhook $tb.Text.Trim())) { & $setMsg 'Dit is geen Discord-webhook (https://discord.com/api/webhooks/...).' 'danger-ink'; return }
        $err = Send-DevPhpNotice ":wave: Testbericht van de devmenu ($env:USERNAME): PHP-patchmeldingen komen hier binnen." $tb.Text.Trim()
        if ($err) { & $setMsg $err 'danger-ink' } else { & $setMsg 'Testbericht verstuurd.' 'success-ink' }
    }
    $cancel = New-KmButton 'Annuleren' '' 'ghost' { $dlg.Close() }
    $y = $H - (& $sz 60)
    $save.Location = [Drawing.Point]::new($W - $pad - $save.Width, $y)
    $test.Location = [Drawing.Point]::new($save.Left - (& $sz 10) - $test.Width, $y)
    $cancel.Location = [Drawing.Point]::new($test.Left - (& $sz 10) - $cancel.Width, $y + (& $sz 4))
    $dlg.Controls.AddRange(@($save, $test, $cancel))
    $dlg.Add_Shown({ [void]$tb.Focus() })
    [void]$dlg.ShowDialog($owner)
    $dlg.Dispose()
}

# $Hosts: the host objects of the SSH dialog (Get-DevSshHostList).
function Show-DevPhpDialog($owner, $Hosts, [string]$Target, [string]$Distro) {
    $sz = { param($n) [int]($n * $script:Zoom) }
    $libs = @((Join-Path $PSScriptRoot 'devssh.ps1'), (Join-Path $PSScriptRoot 'devphp.ps1'))
    $st = @{ Hosts = @($Hosts); Res = @{}; Rows = @(); Idx = @(); Sel = -1; Hover = -1; Checked = @{}; Scanning = @{}; Scans = [Collections.Generic.List[object]]::new()
             Queue = [Collections.Generic.List[object]]::new(); Cur = $null; Misc = [Collections.Generic.List[object]]::new(); FirstScan = $true; Info = $null; Hook = (Get-DevPhpSettings).DiscordWebhook
             ByAlias = @{} }
    foreach ($h in $st.Hosts) { $st.ByAlias[$h.Alias] = $h }
    $pool = [RunspaceFactory]::CreateRunspacePool(1, 8); $pool.Open()

    $W = & $sz 900; $H = & $sz 720; $pad = & $sz 24
    $dlg = New-KmDialog $W $H -NoEsc
    $dlg.Controls.Add((New-KmLabel 'PHP-patches' $pad (& $sz 18) 13 'text' 'Bold'))
    $sub = New-KmLabel '' ($pad + 2) (& $sz 48) 8.5 'text-muted'; $dlg.Controls.Add($sub)
    $close = New-KmButton '' ([string][char]0xE711) 'icon' { $dlg.Close() } 'Sluiten (Esc)'
    $close.Location = [Drawing.Point]::new($W - $close.Width - (& $sz 14), (& $sz 14))
    $hookBtn = New-KmButton '' ([string][char]0xE8BD) 'icon' { Show-DevPhpWebhookDialog $dlg; $st.Hook = (Get-DevPhpSettings).DiscordWebhook; & $showStatus } 'Discord-melding instellen'
    $hookBtn.Location = [Drawing.Point]::new($close.Left - $hookBtn.Width - (& $sz 4), (& $sz 14))
    $dlg.Controls.AddRange(@($close, $hookBtn))

    # Toolbar: scan | select the hosts with a patch | trust unknown host keys.
    $barY = & $sz 84
    $scanBtn = New-KmButton 'Opnieuw scannen' ([string][char]0xE72C) 'primary' { & $scanAll } 'Alle servers scannen (alleen lezen; met sudo zonder wachtwoord worden de apt-lijsten ververst)'
    $scanBtn.Location = [Drawing.Point]::new($pad, $barY)
    $pickBtn = New-KmButton 'Selecteer alles met een patch' '' 'secondary' {
        $st.Checked = @{}; foreach ($k in $st.Res.Keys) { if ($st.Res[$k].State -eq 'patch') { $st.Checked[$k] = $true } }; & $layout
    }
    $pickBtn.Location = [Drawing.Point]::new($scanBtn.Right + (& $sz 10), $barY)
    $keyBtn = New-KmButton 'Host keys vertrouwen' ([string][char]0xE72E) 'secondary' { & $trustKeys } 'Servers waarvan je host key nog niet kent: de key bij de eerste verbinding opslaan (een gewijzigde key blijft geweigerd)'
    $keyBtn.Location = [Drawing.Point]::new($pickBtn.Right + (& $sz 10), $barY); $keyBtn.Visible = $false
    $dlg.Controls.AddRange(@($scanBtn, $pickBtn, $keyBtn))

    $listY = $barY + (& $sz 52); $footH = & $sz 64
    $outer = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new($pad - (& $sz 4), $listY); Size = [Drawing.Size]::new($W - 2 * $pad + (& $sz 8), $H - $listY - $footH); AutoScroll = $true; BackColor = [Drawing.Color]::Transparent }
    $list = [Windows.Forms.Panel]@{ Location = [Drawing.Point]::new(0, 0); Width = $outer.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth; Height = $outer.Height; BackColor = [Drawing.Color]::Transparent }
    Set-DoubleBuffer $outer; Set-DoubleBuffer $list
    $outer.Controls.Add($list); $dlg.Controls.Add($outer)

    # Footer: status left, actions right.
    $footY = $H - $footH + (& $sz 14)
    $patchBtn = New-KmButton 'Patch geselecteerde' ([string][char]0xE896) 'primary' { & $startPatch } 'PHP bijwerken op de geselecteerde servers met een patch: test eerst, productie als laatste'
    $autoBtn = New-KmButton 'Automatisch instellen' ([string][char]0xE823) 'secondary' { & $startSetup } 'unattended-upgrades op de geselecteerde servers: PHP-patches elk uur automatisch, met Discord-melding'
    $status = New-KmLabel '' $pad ($footY + (& $sz 9)) 8 'text-muted'
    $status.AutoSize = $false; $status.AutoEllipsis = $true; $status.Height = & $sz 20
    $dlg.Controls.AddRange(@($patchBtn, $autoBtn, $status))

    $headH = & $sz 40; $rowH = & $sz 58
    $lookOf = {
        param($alias)
        if ($st.Cur -and $st.Cur.Alias -eq $alias) { return 'busy' }
        if ($st.Queue | Where-Object { $_.Alias -eq $alias }) { return 'queued' }
        if ($st.Scanning[$alias]) { return 'scan' }
        $r = $st.Res[$alias]; if ($r) { $r.State }
    }
    $countChecked = { @($st.Checked.Keys | Where-Object { $st.Checked[$_] -and (Test-DevPhpActionable $st.Res[$_]) }).Count }
    $layout = {
        $y = 0
        foreach ($r in $st.Rows) { $r.Y = $y; $r.H = $(if ($r.Kind -eq 'head') { $headH } else { $rowH }); $y += $r.H }
        $list.Height = [Math]::Max($outer.Height, $y + (& $sz 8))
        $res = @($st.Res.Values)
        $n = @($res | Where-Object State -eq 'patch').Count
        $sub.Text = if ($st.Scanning.Count) { "$($st.Hosts.Count) servers $([char]0xB7) scannen ($($st.Scanning.Count) te gaan)..." }
                    else { "$($st.Hosts.Count) servers $([char]0xB7) $n met een patch $([char]0xB7) $(@($res | Where-Object State -eq 'down').Count) onbereikbaar" }
        $k = @($res | Where-Object HostKey).Count
        $keyBtn.Visible = $k -gt 0; if ($k) { Set-KmButtonText $keyBtn "Host keys vertrouwen ($k)" }
        $c = & $countChecked
        Set-KmButtonText $patchBtn "Patch geselecteerde ($c)"
        $patchBtn.Location = [Drawing.Point]::new($W - $pad - $patchBtn.Width, $footY)
        $autoBtn.Location = [Drawing.Point]::new($patchBtn.Left - (& $sz 10) - $autoBtn.Width, $footY)
        $busy = [bool]($st.Cur -or $st.Queue.Count)
        $patchBtn.Enabled = $autoBtn.Enabled = (-not $busy) -and $c -gt 0
        $scanBtn.Enabled = (-not $busy) -and -not $st.Scanning.Count
        & $showStatus
        $list.Invalidate()
    }
    $showStatus = {
        $status.Width = $autoBtn.Left - $pad - (& $sz 16)
        $hook = Test-DevPhpWebhook $st.Hook
        $status.ForeColor = $script:Pal['text-muted']
        $status.Text = if ($st.Info) { $st.Info }
                       elseif ($st.Cur) { "Bezig: $($st.Cur.Alias) ($(if ($st.Cur.Kind -eq 'patch') { 'patchen' } else { 'automatisch instellen' }))$(if ($st.Queue.Count) { ", nog $($st.Queue.Count) in de wachtrij" })" }
                       elseif (-not $hook) { $status.ForeColor = $script:Pal['warning-ink']; 'Geen Discord-webhook ingesteld: het team krijgt geen melding (knop rechtsboven).' }
                       else { "Log: $(Join-Path $script:StateDir 'logs\php.log')" }
    }
    $rebuild = {
        $st.Rows = @(Get-DevSshRows $st.Hosts '')
        $st.Idx = @(for ($i = 0; $i -lt $st.Rows.Count; $i++) { if ($st.Rows[$i].Kind -eq 'host') { $i } })
        if ($st.Sel -lt 0 -and $st.Idx.Count) { $st.Sel = $st.Idx[0] }
        & $layout
    }
    $rowAt = { param([int]$y) for ($i = 0; $i -lt $st.Rows.Count; $i++) { $r = $st.Rows[$i]; if ($y -ge $r.Y -and $y -lt $r.Y + $r.H) { return $i } }; -1 }
    $toggle = {
        param([int]$i)
        if ($i -lt 0 -or $st.Rows[$i].Kind -ne 'host') { return }
        $a = $st.Rows[$i].Host.Alias
        if (-not (Test-DevPhpActionable $st.Res[$a])) { return }
        $st.Checked[$a] = -not $st.Checked[$a]; & $layout
    }

    # ---------- background work ----------
    # Runs one devphp/devssh function in the pool: @{ Ps; Handle }.
    $runBg = {
        param([string]$Fn, [hashtable]$Params)
        $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript({ param($libs, $fn, $prm) foreach ($l in $libs) { . $l }; & $fn @prm }).AddArgument($libs).AddArgument($Fn).AddArgument($Params)
        @{ Ps = $ps; Handle = $ps.BeginInvoke() }
    }
    $scanOne = {
        param([string]$alias, [switch]$AcceptNewKey, $Notify)
        $bg = & $runBg 'Invoke-DevPhpProbe' @{ Alias = $alias; Target = $Target; Distro = $Distro; AcceptNewKey = [bool]$AcceptNewKey }
        $st.Scanning[$alias] = $true
        $st.Scans.Add(@{ Alias = $alias; Ps = $bg.Ps; Handle = $bg.Handle; Notify = $Notify })
        $timer.Start()
    }
    $scanAll = { $st.Info = $null; foreach ($h in $st.Hosts) { if (-not $st.Scanning[$h.Alias]) { & $scanOne $h.Alias } }; & $layout }
    $trustKeys = {
        $todo = @($st.Res.Values | Where-Object HostKey | ForEach-Object Alias)
        if (-not $todo.Count) { return }
        $text = "De host key van deze $($todo.Count) servers is nog niet bekend op deze pc:`n`n  $($todo -join "`n  ")`n`nBij de eerste verbinding opslaan in known_hosts (zoals 'yes' typen bij een nieuwe server)? Een gewijzigde key blijft geweigerd."
        if ([Windows.Forms.MessageBox]::Show($dlg, $text, 'Host keys vertrouwen', 'YesNo', 'Question', 'Button2') -ne 'Yes') { return }
        foreach ($a in $todo) { & $scanOne $a -AcceptNewKey }
        & $layout
    }
    # Fire-and-forget Discord notice (never blocks the UI).
    $notice = {
        param([string]$text)
        $hook = $st.Hook
        if (-not $text -or -not (Test-DevPhpWebhook $hook)) { return }
        $st.Misc.Add((& $runBg 'Send-DevPhpNotice' @{ Text = $text; Webhook = $hook }))
    }
    $envLabel = { param([string]$alias) $h = $st.ByAlias[$alias]; if ($h) { $script:SshEnvs[$h.Env].Chip } else { '?' } }

    # Queue: one host at a time. sudo -n hosts in a runspace, the others in a console window (sudo password).
    $enqueue = {
        param([string]$kind, $targets)
        foreach ($t in $targets) { $st.Queue.Add(@{ Kind = $kind; Alias = $t.Alias; Tty = ($kind -eq 'patch') -or -not $st.Res[$t.Alias].Sudo; Before = $st.Res[$t.Alias] }) }
        Write-DevPhpLog "$kind gestart door $env:USERNAME op: $(@($targets | ForEach-Object Alias) -join ', ')"
        & $nextJob
    }
    $nextJob = {
        if ($st.Cur -or -not $st.Queue.Count) { & $layout; return }
        $job = $st.Queue[0]; $st.Queue.RemoveAt(0); $st.Cur = $job
        $hook = $st.Hook
        try {
            if ($job.Tty -and $job.Kind -eq 'patch') {
                $banner = "PHP-patch: $($job.Alias) ($(& $envLabel $job.Alias))"
                $job.Proc = Start-DevPhpConsole $job.Alias (Get-DevPhpRemote (Get-DevPhpBash ($script:PhpDetach + $script:PhpPatch)) tty -Banner $banner) $Target $Distro
            } else {
                # Background run; for a setup on a sudo-password host only the upload (the console follows).
                $prm = @{ Alias = $job.Alias; Target = $Target; Distro = $Distro; Webhook = $hook }
                $bg = if ($job.Tty) { $job.Stage = 'upload'; & $runBg 'Send-DevPhpSetupFile' $prm }
                      else { $prm.Kind = $job.Kind; & $runBg 'Invoke-DevPhpJob' $prm }
                $job.Ps = $bg.Ps; $job.Handle = $bg.Handle
            }
        } catch { & $finishJob 1 "Starten mislukt: $($_.Exception.Message)"; return }
        $timer.Start(); & $layout
    }
    $finishJob = {
        param([int]$code, [string]$out)
        $job = $st.Cur; $st.Cur = $null
        if ($job.Ps) { $job.Ps.Dispose() }
        Write-DevPhpLog "$($job.Kind) $($job.Alias) $(if ($job.Tty) { '(console)' } else { '(achtergrond)' }): exitcode $code$(if ($out) { "`n$($out.TrimEnd())" })"
        # Rescan; the notice goes out when the new state is known.
        & $scanOne $job.Alias -Notify @{ Kind = $job.Kind; Code = $code; Before = $job.Before }
        if ($code -ne 0 -and $code -ne 3 -and $st.Queue.Count) {
            $timer.Stop()
            $left = @($st.Queue | ForEach-Object Alias) -join ', '
            $what = if ($job.Kind -eq 'patch') { 'De patch' } else { 'Automatisch instellen' }
            if ([Windows.Forms.MessageBox]::Show($dlg, "$what op $($job.Alias) is mislukt (exitcode $code). Zie logs\php.log.`n`nDoorgaan met: $left?", 'PHP-patches', 'YesNo', 'Warning', 'Button2') -ne 'Yes') {
                Write-DevPhpLog "gestopt na fout op $($job.Alias); niet uitgevoerd: $left"; $st.Queue.Clear()
            }
            $timer.Start()
        }
        & $nextJob
    }

    $confirmTargets = {
        param([string]$title, [string]$intro, $targets, [string]$outro)
        $lines = @($targets | ForEach-Object { $r = $st.Res[$_.Alias]
            "  $(& $envLabel $_.Alias)  $($_.Alias)  $(Format-DevPhpVersions $r)$(if ($r.Patch) { " $([char]0x2192) $($r.Patch)" })$(if (-not $r.Sudo) { '  (sudo-wachtwoord nodig)' })" })
        $prd = @($targets | Where-Object { $_.Env -eq 'prd' }).Count
        $text = "$intro`n`n$($lines -join "`n")`n`n$outro"
        if ($prd) { $text += "`n`nLet op: $prd productieserver$(if ($prd -gt 1) { 's' }) (live-omgeving)." }
        if (-not (Test-DevPhpWebhook $st.Hook)) { $text += "`n`nGeen Discord-webhook ingesteld: het team krijgt geen melding." }
        [Windows.Forms.MessageBox]::Show($dlg, $text, $title, 'YesNo', $(if ($prd) { 'Warning' } else { 'Question' }), 'Button2') -eq 'Yes'
    }
    $checkedHosts = {
        param([scriptblock]$filter)
        @($st.Hosts | Where-Object { $st.Checked[$_.Alias] -and (Test-DevPhpActionable $st.Res[$_.Alias]) } | Where-Object $filter |
          Sort-Object { Get-DevPhpOrder $_.Env }, Alias)
    }
    $startPatch = {
        $targets = & $checkedHosts { $st.Res[$_.Alias].State -eq 'patch' }
        if (-not $targets.Count) { [void][Windows.Forms.MessageBox]::Show($dlg, 'Geen van de geselecteerde servers heeft een PHP-patch klaarstaan.', 'PHP-patches'); return }
        if (-not (& $confirmTargets 'PHP patchen' "PHP bijwerken op $($targets.Count) server$(if ($targets.Count -gt 1) { 's' }), in deze volgorde:" $targets 'Alleen de geïnstalleerde PHP-versies krijgen hun patch (8.2 blijft 8.2). Daarna worden alleen de draaiende php-fpm-versies herstart (en apache2 bij mod_php); alle webdiensten die vooraf draaiden, worden gecontroleerd en zo nodig weer gestart. Elke server krijgt een eigen terminalvenster: druk daar na afloop op Enter, dan volgt de volgende. Loopt op de server los van je verbinding door (log: /var/log/devmenu-php.log).')) { return }
        & $enqueue 'patch' $targets
    }
    $startSetup = {
        $targets = & $checkedHosts { $true }
        if (-not $targets.Count) { return }
        $outro = "Installeert unattended-upgrades en needrestart en laat apt elk uur naar beveiligingspatches kijken: die van Ubuntu en de PHP-patches uit de PHP-PPA (alleen binnen de geïnstalleerde PHP-versies). php-fpm herstart zichzelf bij een update; andere diensten worden nooit automatisch herstart. PHP-updates komen in Discord. Nooit een automatische reboot."
        if (-not (& $confirmTargets 'Automatisch instellen' "Automatische PHP-patches instellen op $($targets.Count) server$(if ($targets.Count -gt 1) { 's' }):" $targets $outro)) { return }
        & $enqueue 'setup' $targets
    }

    $timer = [Windows.Forms.Timer]@{ Interval = 250 }
    $timer.Add_Tick({
        $changed = $false
        foreach ($s in @($st.Scans)) {
            if (-not $s.Handle.IsCompleted) { continue }
            try { $r = $s.Ps.EndInvoke($s.Handle) | Select-Object -Last 1 }
            catch { $r = ConvertFrom-DevPhpProbe $s.Alias '' -1 "$($_.Exception.Message)" }
            $s.Ps.Dispose(); [void]$st.Scans.Remove($s); $st.Scanning.Remove($s.Alias)
            if ($r) { $st.Res[$s.Alias] = $r }
            if ($s.Notify) { & $notice (Format-DevPhpNotice $s.Notify.Kind $s.Alias (& $envLabel $s.Alias) $s.Notify.Code $s.Notify.Before $r) }
            $changed = $true
        }
        if ($st.FirstScan -and -not $st.Scanning.Count -and $changed) {
            $st.FirstScan = $false
            foreach ($k in $st.Res.Keys) { if ($st.Res[$k].State -eq 'patch') { $st.Checked[$k] = $true } }
        }
        foreach ($m in @($st.Misc)) { if ($m.Handle.IsCompleted) { try { $err = $m.Ps.EndInvoke($m.Handle) | Select-Object -Last 1; if ($err) { Write-DevPhpLog $err } } catch {}; $m.Ps.Dispose(); [void]$st.Misc.Remove($m) } }
        $job = $st.Cur
        if ($job) {
            if ($job.Proc -and $job.Proc.HasExited) { $code = $job.Proc.ExitCode; $job.Proc.Dispose(); $job.Proc = $null; & $finishJob $code $null; $changed = $true }
            elseif ($job.Handle -and $job.Handle.IsCompleted) {
                try { $res = $job.Ps.EndInvoke($job.Handle) | Select-Object -Last 1 } catch { $res = @{ Code = 1; Out = $_.Exception.Message; Err = $_.Exception.Message } }
                $job.Ps.Dispose(); $job.Ps = $null; $job.Handle = $null
                if ($job.Stage -eq 'upload') {
                    $job.Stage = $null
                    if ($res.Code -ne 0) { & $finishJob $res.Code "Uploaden mislukt: $($res.Err)" }
                    else {
                        try { $job.Proc = Start-DevPhpConsole $job.Alias (Get-DevPhpRemote 'bash ~/.devmenu-php/setup.sh' tty -Cleanup 'rm -f ~/.devmenu-php/setup.sh' -Banner "Automatisch instellen: $($job.Alias) ($(& $envLabel $job.Alias))") $Target $Distro }
                        catch { & $finishJob 1 "Starten mislukt: $($_.Exception.Message)" }
                    }
                } else { & $finishJob $res.Code $res.Out }
                $changed = $true
            }
        }
        if ($changed) { & $layout }
        if (-not $st.Scans.Count -and -not $st.Misc.Count -and -not $st.Cur) { $timer.Stop() }
    })

    # ---------- painting and input ----------
    $list.Add_Paint({
        $P = $script:Pal; $g = $_.Graphics; $z = $script:Zoom
        $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
        $w = $this.Width
        $sfC = [Drawing.StringFormat]::new(); $sfC.Alignment = 'Center'; $sfC.LineAlignment = 'Center'
        $sfL = [Drawing.StringFormat]::new(); $sfL.LineAlignment = 'Center'; $sfL.Trimming = 'EllipsisCharacter'; $sfL.FormatFlags = 'NoWrap'
        if (-not $st.Rows.Count) {
            $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString('Geen servers in je SSH-config', (Get-KmFont 11 'Bold'), $tb, [Drawing.RectangleF]::new(0, 60 * $z, $w, 30 * $z), $sfC); $tb.Dispose()
            $sfC.Dispose(); $sfL.Dispose(); return
        }
        $clip = $_.ClipRectangle
        for ($i = 0; $i -lt $st.Rows.Count; $i++) {
            $r = $st.Rows[$i]
            if ($r.Y + $r.H -lt $clip.Top -or $r.Y -gt $clip.Bottom) { continue }
            $e = $script:SshEnvs[$r.Env]; $col = $P[$e.Tok]
            if ($r.Kind -eq 'head') {
                $cy = $r.Y + $r.H / 2 + 4 * $z; $d = 8 * $z
                $b = [Drawing.SolidBrush]::new($col); $g.FillEllipse($b, 6 * $z, $cy - $d / 2, $d, $d); $b.Dispose()
                $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString("$($e.Label)  ($($r.Count))", (Get-KmFont 9.5 'Bold'), $tb, [Drawing.RectangleF]::new(20 * $z, $cy - 12 * $z, $w, 24 * $z), $sfL); $tb.Dispose()
                continue
            }
            $a = $r.Host.Alias; $res = $st.Res[$a]; $sel = $i -eq $st.Sel; $hov = $i -eq $st.Hover
            $x = 4 * $z; $y = $r.Y + 3 * $z; $rw = $w - 8 * $z; $rh = $r.H - 6 * $z; $rad = 12 * $z
            if ($sel -or $hov) { Add-KmShadow $g $x $y $rw $rh $rad 'sm' }
            $path = New-RoundPath $x $y $rw $rh $rad
            $b = [Drawing.SolidBrush]::new($(if ($sel -or $hov) { $P['hover'] } else { $P['surface'] })); $g.FillPath($b, $path); $b.Dispose()
            $pen = [Drawing.Pen]::new($(if ($sel) { $P['accent'] } else { $P['border'] }), $(if ($sel) { 2 * $z } else { 1 })); $g.DrawPath($pen, $path); $pen.Dispose()
            $g.SetClip($path); $b = [Drawing.SolidBrush]::new($col); $g.FillRectangle($b, $x, $y, $(if ($r.Env -eq 'prd') { 6 } else { 4 }) * $z, $rh); $b.Dispose(); $g.ResetClip()
            $path.Dispose()

            # Checkbox (only for hosts that can be patched or set up).
            $cbx = $x + 18 * $z; $cbs = 18 * $z; $cby = $y + ($rh - $cbs) / 2
            if (Test-DevPhpActionable $res) {
                $on = [bool]$st.Checked[$a]
                $cp = New-RoundPath $cbx $cby $cbs $cbs (5 * $z)
                if ($on) { $b = [Drawing.SolidBrush]::new($P['accent']); $g.FillPath($b, $cp); $b.Dispose()
                           $ib = [Drawing.SolidBrush]::new($P['on-accent']); $g.DrawString([string][char]0xE73E, (Get-KmFont 8 -Icon), $ib, [Drawing.RectangleF]::new($cbx, $cby + 1, $cbs, $cbs), $sfC); $ib.Dispose() }
                else { $pen = [Drawing.Pen]::new($P['border'], 1.5 * $z); $g.DrawPath($pen, $cp); $pen.Dispose() }
                $cp.Dispose()
            }

            # Status chip on the right.
            $look = & $lookOf $a
            $lk = if ($look) { $script:PhpLook[$look] } else { @('Nog niet gescand', 'text-muted') }
            $chip = if ($look -eq 'patch' -and $res.Patch) { "Patch $($res.Patch)" } elseif ($look -eq 'down' -and $res.HostKey) { 'Host key onbekend' } else { $lk[0] }
            $tok = $lk[1]
            $cf = Get-KmFont 7.5 'Bold'; $cw = $g.MeasureString($chip, $cf).Width + 18 * $z; $ch = 22 * $z
            $cx = $x + $rw - $cw - 14 * $z; $ccy = $y + ($rh - $ch) / 2
            $soft = if ($P["$tok-soft"]) { $P["$tok-soft"] } else { $P['subtle'] }
            $ink = if ($P["$tok-ink"]) { $P["$tok-ink"] } else { $P['text-muted'] }
            $cp = New-RoundPath $cx $ccy $cw $ch ($ch / 2); $b = [Drawing.SolidBrush]::new($soft); $g.FillPath($b, $cp); $b.Dispose(); $cp.Dispose()
            $ib = [Drawing.SolidBrush]::new($ink); $g.DrawString($chip, $cf, $ib, [Drawing.RectangleF]::new($cx, $ccy + 1, $cw, $ch), $sfC); $ib.Dispose()

            # Alias and details.
            $tx = $cbx + $cbs + 14 * $z; $maxW = $cx - $tx - 12 * $z
            $tb = [Drawing.SolidBrush]::new($P['text']); $g.DrawString($a, (Get-KmFont 10 'Bold'), $tb, [Drawing.RectangleF]::new($tx, $y + 6 * $z, $maxW, 24 * $z), $sfL); $tb.Dispose()
            $detailTok = if ($res -and ($res.NoSource.Count -or $res.Eol.Count)) { 'danger-ink' } else { 'text-muted' }
            $mb = [Drawing.SolidBrush]::new($P[$detailTok]); $g.DrawString((Format-DevPhpDetail $res), (Get-KmFont 8), $mb, [Drawing.RectangleF]::new($tx, $y + 29 * $z, $maxW, 20 * $z), $sfL); $mb.Dispose()
        }
        $sfC.Dispose(); $sfL.Dispose()
    })
    $list.Add_MouseMove({ $i = & $rowAt $_.Y; if ($i -ge 0 -and $st.Rows[$i].Kind -ne 'host') { $i = -1 }; if ($i -ne $st.Hover) { $st.Hover = $i; $this.Cursor = $(if ($i -ge 0) { 'Hand' } else { 'Default' }); $this.Invalidate() } })
    $list.Add_MouseLeave({ if ($st.Hover -ge 0) { $st.Hover = -1; $this.Invalidate() } })
    $list.Add_MouseDown({
        $i = & $rowAt $_.Y; if ($i -lt 0 -or $st.Rows[$i].Kind -ne 'host') { return }
        $st.Sel = $i
        if ($_.Button -eq 'Left') { & $toggle $i } else { $this.Invalidate() }
    })

    # Right-click: rescan, trust the host key, connect, log.
    $menu = [Windows.Forms.ContextMenuStrip]@{ ShowImageMargin = $false }
    $mi = { param($text, [scriptblock]$do) $it = $menu.Items.Add($text); $it.Tag = $do; $it.Add_Click({ & $this.Tag }); $it }
    [void](& $mi 'Opnieuw scannen' { & $scanOne $st.Rows[$st.Sel].Host.Alias; & $layout })
    $trustOne = & $mi 'Host key vertrouwen en scannen' {
        $a = $st.Rows[$st.Sel].Host.Alias
        if ([Windows.Forms.MessageBox]::Show($dlg, "De host key van $a opslaan in known_hosts bij de eerste verbinding? Een gewijzigde key blijft geweigerd.", 'Host key vertrouwen', 'YesNo', 'Question', 'Button2') -eq 'Yes') { & $scanOne $a -AcceptNewKey; & $layout }
    }
    [void](& $mi 'Verbinden (SSH)' { $h = $st.Rows[$st.Sel].Host; Start-DevSsh $h $Target $Distro $null })
    [void]$menu.Items.Add('-')
    [void](& $mi 'Log openen' { $f = Join-Path $script:StateDir 'logs\php.log'; if (Test-Path $f) { Start-Process notepad.exe -ArgumentList "`"$f`"" } })
    $menu.Add_Opening({ if ($st.Sel -lt 0) { $_.Cancel = $true; return }; $trustOne.Visible = [bool]$st.Res[$st.Rows[$st.Sel].Host.Alias].HostKey })
    $list.ContextMenuStrip = $menu

    $move = {
        param([int]$Step)
        $idx = $st.Idx; if (-not $idx.Count) { return }
        $pos = [array]::IndexOf($idx, $st.Sel)
        $pos = [Math]::Max(0, [Math]::Min($idx.Count - 1, $(if ($pos -lt 0) { 0 } else { $pos + $Step })))
        $st.Sel = $idx[$pos]; $r = $st.Rows[$st.Sel]; $top = -$outer.AutoScrollPosition.Y
        if ($r.Y -lt $top) { $outer.AutoScrollPosition = [Drawing.Point]::new(0, $r.Y) }
        elseif ($r.Y + $r.H -gt $top + $outer.ClientSize.Height) { $outer.AutoScrollPosition = [Drawing.Point]::new(0, $r.Y + $r.H - $outer.ClientSize.Height) }
        $list.Invalidate()
    }
    $dlg.Add_KeyDown({
        $e = $_; $k = $e.KeyCode
        if ($k -eq 'Escape') { $dlg.Close() }
        elseif ($k -eq 'Down') { & $move 1 }
        elseif ($k -eq 'Up') { & $move -1 }
        elseif ($k -eq 'Space') { & $toggle $st.Sel }
        else { return }
        $e.Handled = $true; $e.SuppressKeyPress = $true
    })
    # A running console patch goes on when the dialog closes, but nobody tracks it any more: ask first.
    $dlg.Add_FormClosing({
        if (($st.Cur -or $st.Queue.Count -or ($st.Scans | Where-Object Notify)) -and [Windows.Forms.MessageBox]::Show($dlg, "Er loopt nog een patch of de afronding ervan (Discord-melding). Sluiten stopt de wachtrij; wat al op de server draait, loopt door, maar zonder melding.`n`nToch sluiten?", 'PHP-patches', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { $_.Cancel = $true }
    })

    $dlg.Add_Shown({ & $rebuild; & $scanAll })
    [void]$dlg.ShowDialog($owner)
    $timer.Stop(); $timer.Dispose(); $menu.Dispose()
    # Never wait here: a runspace blocked in ssh would freeze the devmenu. ssh ends by itself (timeouts), the
    # server side is detached anyway; the pool closes in the background.
    foreach ($s in @($st.Scans) + @($st.Misc) + @($st.Cur)) { if ($s -and $s.Ps) { try { [void]$s.Ps.BeginStop($null, $null) } catch {} } }
    [void]$pool.BeginClose($null, $null)
    $dlg.Dispose()
}
