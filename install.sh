#!/usr/bin/env bash
# Community wrapper for BGN CCTV guide v3.2.1. No embedded credentials.
set -Eeuo pipefail
umask 077
VERSION=1.1.0
VPN_URL=https://vpn-cctv.bgn.go.id/setup-linux
PORTAL=https://cctv-sipgn.bgn.go.id/sign-in
CENTRAL=10.128.0.3
if [[ ${1:-} == --help ]]; then echo 'Usage: bash install.sh (interactive Ubuntu gateway setup)'; exit 0; fi
[[ -t 1 ]] || { echo 'Jalankan dari terminal interaktif.' >&2; exit 1; }
exec 3<>/dev/tty
TMP=''
trap '[[ -z $TMP ]] || rm -rf -- "$TMP"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'printf "\n[ERROR] Tahap gagal (baris %s). Jalankan ulang untuk melanjutkan.\n" "$LINENO" >&2' ERR
say(){ printf '\n%s\n' "$*"; }
ok(){ printf '[OK] %s\n' "$*"; }
warn(){ printf '[PERHATIAN] %s\n' "$*"; }
ask(){ printf '%s [y/N]: ' "$*" >&3; local a; read -r a <&3 || exit 1; [[ $a =~ ^[Yy]$ ]]; }
prompt(){ printf '%s' "$1" >&3; read -r "$2" <&3 || exit 1; }
run(){ if (( EUID == 0 )); then "$@"; else sudo "$@"; fi; }
ensure_packages(){
 local package status; local -a missing=()
 for package in "$@"; do
  status=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null) || status=''
  [[ $status == 'install ok installed' ]] || missing+=("$package")
 done
 ((${#missing[@]})) || return 0
 warn "Paket yang belum terpasang: ${missing[*]}"
 ask 'Pasang paket yang diperlukan melalui apt?' || { warn 'Paket diperlukan untuk tahap ini.'; return 1; }
 run apt-get update && run apt-get install -y "${missing[@]}" || { warn 'Pemasangan paket gagal; periksa koneksi dan konfigurasi apt.'; return 1; }
 for package in "${missing[@]}"; do
  status=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null) || status=''
  [[ $status == 'install ok installed' ]] || { warn "Paket $package belum terpasang."; return 1; }
 done
}
require_commands(){
 local command missing=0
 for command in "$@"; do
  if ! command -v "$command" >/dev/null 2>&1; then warn "Perintah $command tidak ditemukan; periksa atau pasang ulang paketnya."; missing=1; fi
 done
 ((missing == 0))
}
exists(){ [[ $(systemctl show -p LoadState --value "$1" 2>/dev/null) == loaded ]]; }
agent(){ local s; for s in onvif-agent.service cctv-agent.service; do if exists "$s"; then printf '%s\n' "$s"; fi; done; }
choose_agent(){ local -a a; mapfile -t a < <(agent); SERVICE=''; case ${#a[@]} in 0) return 1;; 1) SERVICE=${a[0]};; *) warn 'Kedua service ditemukan. Pilih sesuai instalasi BGN.'; select SERVICE in "${a[@]}"; do [[ -n $SERVICE ]] && break; done <&3;; esac; }
check_ping(){ if ping -c 4 -W 3 "$1"; then ok "Ping $1 berhasil (periksa packet loss)."; else warn "Ping $1 gagal."; return 1; fi; }
valid_ip(){ local x; local -a parts; [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1; IFS=. read -ra parts <<< "$1"; for x in "${parts[@]}"; do [[ $x == 0 || $x != 0* ]] && ((10#$x <= 255)) || return 1; done; }
preflight(){
 say '=== Persiapan Ubuntu ==='
 [[ -r /etc/os-release ]] || { warn 'OS tidak diketahui'; return 1; }
 . /etc/os-release
 [[ $ID == ubuntu ]] && dpkg --compare-versions "$VERSION_ID" ge 24.04 || { warn 'Diperlukan Ubuntu minimal 24.04.'; return 1; }
 [[ -d /run/systemd/system ]] || { warn 'Systemd tidak aktif.'; return 1; }
 printf 'OS: %s\nArsitektur: %s\n' "$PRETTY_NAME" "$(uname -m)"
 ensure_packages iproute2 curl ca-certificates iputils-ping || return 1
 require_commands ip curl ping || return 1
 free -h; df -h /
 ip -brief address
 run true
 ok 'Dependensi dasar tersedia.'
}
# Discovery is limited to a selected directly connected IPv4 LAN.
DVRS=()
add_dvr(){ local addr=$1 old; for old in "${DVRS[@]}"; do [[ $old != "$addr" ]] || return 0; done; DVRS+=("$addr"); }
lan_ranges(){
 ip -o -4 addr show scope global | python3 -c 'import sys,ipaddress
for line in sys.stdin:
 p=line.split(); iface=p[1].split("@")[0]
 if iface.startswith(("tailscale","tun","tap","wg","docker","veth","br-","virbr")): continue
 a=ipaddress.ip_interface(p[3]); n=a.network
 if a.ip.is_global or a.ip.is_multicast or a.ip.is_link_local: continue
 if n.prefixlen < 24: n=ipaddress.ip_network(str(a.ip)+"/24",strict=False)
 print(iface, str(n), str(a.ip))'
}
parse_scan(){ awk '/Ports:/{ip=$2; sub(/^.*Ports: /, ""); sub(/\t.*$/, ""); n=split($0,p,", "); out=""; for(i=1;i<=n;i++){split(p[i],f,"/"); if(f[2]=="open") out=out (out?",":"") f[1]} if(out!="") print ip, out}' ; }
scan_dvr(){
 local -a ranges=() rows=() candidates=() picks=(); local sel iface subnet own raw addr opened label i x
 ensure_packages iproute2 nmap python3 || return 1
 require_commands ip nmap python3 awk sed || return 1
 local range_output
 if ! range_output=$(lan_ranges); then warn 'Gagal membaca jaringan lokal. Gunakan input manual.'; return 1; fi
 mapfile -t ranges < <(printf '%s\n' "$range_output" | sed '/^$/d')
 ((${#ranges[@]})) || { warn 'Tidak ada interface LAN IPv4 yang cocok. Gunakan input manual.'; return 1; }
 say 'Pilih jaringan lokal milik Anda (maksimal /24 per scan):'
 for i in "${!ranges[@]}"; do printf '%s. %s\n' "$((i+1))" "${ranges[i]}"; done
 prompt 'Nomor jaringan (0 = batal): ' sel
 [[ $sel =~ ^[1-9][0-9]{0,3}$ ]] && ((sel<=${#ranges[@]})) || return 1
 read -r iface subnet own <<< "${ranges[sel-1]}"
 warn "Scan TCP pada $subnet ($iface). Hanya lakukan pada jaringan yang Anda berwenang kelola."
 ask 'Mulai scan kandidat DVR/NVR/IP camera?' || return 1
 # No authentication, no default password attempts, no vulnerability scripts.
 if ! raw=$(nmap -n -sT -Pn --open --max-retries 1 --host-timeout 12s -p 80,443,554,8000,8080,8554,8899,34567,37777,9000,6036 -oG - "$subnet"); then warn 'Scan gagal. Gunakan input manual.'; return 1; fi
 mapfile -t rows < <(printf '%s\n' "$raw" | parse_scan)
 say 'Kandidat ditemukan (port terbuka bukan bukti merek/jenis perangkat):'
 for x in "${rows[@]}"; do
  read -r addr opened <<< "$x"; [[ $addr != "$own" ]] || continue
  label='HTTP/HTTPS atau layanan lain; perlu verifikasi'
  case ",$opened," in *,554,*|*,8554,*|*,8000,*|*,37777,*|*,34567,*|*,8899,*|*,9000,*|*,6036,*) label='Kemungkinan perangkat CCTV';; esac
  candidates+=("$addr")
  printf '%2d. %-15s port %-28s %s\n' "${#candidates[@]}" "$addr" "$opened" "$label"
 done
 ((${#candidates[@]})) || { warn 'Tidak ada kandidat; perangkat bisa memakai port berbeda atau berada di segmen lain.'; return 1; }
 while true; do
  prompt 'Pilih nomor (contoh 1,3; 0 = batal): ' sel
  [[ $sel != 0 ]] || return 1
  sel=${sel//[[:space:]]/}
  if [[ ! $sel =~ ^[1-9][0-9]{0,3}(,[1-9][0-9]{0,3})*$ ]]; then warn 'Format pilihan tidak valid.'; continue; fi
  IFS=, read -ra picks <<< "$sel"
  local good=1
  for i in "${picks[@]}"; do if ((i>${#candidates[@]})); then good=0; fi; done
  ((good)) || { warn 'Nomor di luar daftar.'; continue; }
  for i in "${picks[@]}"; do add_dvr "${candidates[i-1]}"; done
  return 0
 done
}
manual_dvr(){
 local addr
 while true; do
  prompt 'IP lokal DVR/NVR (kosong = selesai/batal): ' addr
  [[ -n $addr ]] || return 0
  if valid_ip "$addr" && [[ $addr != 0.* && $addr != 127.* && $addr != 169.254.* ]] && (( ${addr%%.*} < 224 )); then add_dvr "$addr"; else warn 'IPv4 tidak valid untuk DVR.'; continue; fi
  ask 'Tambah IP lain?' || return 0
 done
}
select_dvrs(){
 local mode
 DVRS=()
 while true; do
  say '=== Pemilihan DVR/NVR ==='
  printf '%s\n' '1. Deteksi otomatis jaringan lokal (lintas merek)' '2. Input IP manual' '0. Batal'
  prompt 'Pilihan: ' mode
  case $mode in
   1) if scan_dvr; then if ask 'Tambahkan IP manual lainnya?'; then manual_dvr; fi; else warn 'Deteksi tidak menghasilkan pilihan; gunakan menu manual.'; fi;;
   2) manual_dvr;;
   0) return 1;;
   *) warn 'Pilihan tidak valid.';;
  esac
  if ((${#DVRS[@]})); then printf 'DVR/NVR terpilih: %s\n' "${DVRS[@]}"; ask 'Konfirmasi daftar perangkat?' && return 0; DVRS=(); fi
 done
}
network(){
 say '=== Pengujian jaringan ==='
 ensure_packages iproute2 iputils-ping curl ca-certificates || return 1
 require_commands ip ping curl || return 1
 select_dvrs || return 1
 local addr
 for addr in "${DVRS[@]}"; do
  say "--- DVR/NVR $addr ---"
  ip route get "$addr" || true
  check_ping "$addr" || { ask 'Ping DVR gagal. Lanjut hanya jika sudah memastikan akses lokal?' || return 1; }
 done
 check_ping google.com || { warn 'ICMP mungkin diblokir; menguji HTTPS.'; curl -fsS --max-time 15 -o /dev/null https://www.google.com/ || return 1; }
}
vpn_check(){
 command -v tailscale >/dev/null || return 1
 ip -brief address show tailscale0 || return 1
 tailscale status || return 1
 check_ping "$CENTRAL"
}
vpn(){
 say '=== VPN BGN ==='
 ensure_packages iproute2 iputils-ping curl ca-certificates || return 1
 require_commands ip ping curl || return 1
 if vpn_check; then warn 'VPN dapat menjangkau server. Pastikan identitas SPPG benar.'; ask 'Identitas VPN sudah sesuai dan lewati instalasi?' && return 0; fi
 warn 'Installer resmi akan berjalan sebagai root. Siapkan Site ID dan email Kepala SPPG sesuai SIPHR.'
 ask 'Unduh installer VPN resmi BGN?' || return 1
 TMP=$(mktemp -d)
 curl --fail --silent --show-error --proto '=https' --max-time 120 "$VPN_URL" -o "$TMP/vpn.sh"
 bash -n "$TMP/vpn.sh"
 if ask 'Tinjau isi skrip sebelum eksekusi?'; then
  if command -v less >/dev/null; then less "$TMP/vpn.sh" <&3; else cat "$TMP/vpn.sh"; fi
 fi
 ask 'Jalankan skrip VPN resmi dengan sudo?' || return 1
 run bash "$TMP/vpn.sh" <&3
 rm -rf -- "$TMP"; TMP=''
 vpn_check
}
install_agent(){
 say '=== CCTV Agent ==='
 if choose_agent; then if systemctl is-active --quiet "$SERVICE"; then ask "Service $SERVICE aktif. Lewati instalasi ulang jika unit SPPG benar?" && return 0; fi; fi
 printf '%s\n' "Buka $PORTAL pada browser gateway." 'Login SSO > Pengaturan > Profil. Cocokkan ID SPPG dan lokasi.' 'Pilih Cara lain: unduh script. Simpan skrip resmi di Downloads, bukan di repository Git.'
 while true; do
  prompt 'Path file install-*.sh (kosong = batal): ' FILE
  [[ -n $FILE ]] || return 1
  FILE=${FILE/#\~\//$HOME/}
  if [[ -f $FILE && ! -L $FILE && ${FILE##*/} == install-*.sh ]]; then break; fi
  warn 'File tidak ditemukan atau bukan installer yang valid.'
 done
 warn 'Pastikan file berasal dari portal resmi untuk SPPG ini. Jangan bagikan file atau token.'
 ask 'Konfirmasi asal file dan jalankan installer resmi sebagai root?' || return 1
 TMP=$(mktemp -d)
 cp -- "$FILE" "$TMP/agent.sh"
 bash -n "$TMP/agent.sh"
 (cd "$TMP"; run bash ./agent.sh <&3)
 rm -rf -- "$TMP"; TMP=''
 choose_agent || { warn 'Service agent belum ditemukan. Periksa hasil installer.'; return 1; }
 run systemctl restart "$SERVICE"
 systemctl is-active --quiet "$SERVICE" || return 1
 ok "$SERVICE aktif"
 if ask 'Hapus file installer asli yang mengandung secret?'; then rm -- "$FILE"; else warn 'Hapus file installer secara manual setelah selesai.'; fi
}
reliability(){
 say '=== Operasional 24/7 (opsional) ==='
 if ask 'Nonaktifkan sleep dan hibernasi pada PC dedicated?'; then run systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target; fi
 if ask 'Aktifkan autostart Tailscale dan agent?'; then
  run systemctl enable --now tailscaled.service
  choose_agent || return 1
  run systemctl enable --now "$SERVICE"
 fi
 if choose_agent && ask "Tambahkan Restart=on-failure pada $SERVICE?"; then
  local dir="/etc/systemd/system/$SERVICE.d" file
  file="$dir/90-bgn-gateway-recovery.conf"
  if run test -e "$file"; then warn 'Override sudah ada; tidak ditimpa.'; else
   run mkdir -p "$dir"
   printf '[Service]\nRestart=on-failure\nRestartSec=10s\n' | run tee "$file" >/dev/null
   run systemctl daemon-reload
   run systemctl restart "$SERVICE"
  fi
 fi
 warn 'Atur BIOS Restore AC Power Loss = Power On secara manual. Script tidak dapat mengubah BIOS secara universal.'
}
portal(){
 say '=== Konfigurasi portal (manual) ==='
 if ((${#DVRS[@]})); then printf 'IP DVR/NVR untuk didaftarkan: %s\n' "${DVRS[@]}"; fi
 cat <<TEXT
$PORTAL
1. Pengaturan > Profil: pastikan agent terhubung, ID dan lokasi benar.
2. Pengaturan > Perangkat: pastikan gateway terdeteksi/disetujui.
3. NVR/DVR: Atur atau Tambah NVR/DVR; masukkan IP dan kredensial langsung di portal.
4. Simpan NVR > Kelola channel > Cari channel.
5. Kamera: Atur kamera; jika tidak ditemukan, Tambah Kamera manual dengan RTSP tanpa kredensial pada URL.
6. Atur ruangan dan mode capture RTSP, simpan, cek status Terhubung.
7. Verifikasi live feed dan playback; minta validasi Tim BGN Pusat.
8. Lengkapi checklist 8 poin dan BAST (halaman 80 panduan).
TEXT
}
verify(){
 say '=== Verifikasi lokal ==='
 ensure_packages iproute2 iputils-ping || return 1
 require_commands ip ping || return 1
 local failed=0
 vpn_check || failed=1
 if choose_agent; then
  systemctl is-active "$SERVICE" || failed=1
  systemctl is-enabled "$SERVICE" || warn 'Agent belum enabled.'
  printf 'Diagnostik lokal: sudo journalctl -u %s -n 50 --no-pager\n' "$SERVICE"
 else warn 'Agent belum ditemukan.'; failed=1; fi
 systemctl is-enabled tailscaled.service || warn 'Tailscale belum enabled.'
 warn 'Jangan bagikan log yang memuat token atau kredensial.'
 portal
 if ((failed)); then warn 'Verifikasi lokal belum lulus.'; return 1; fi
 ok 'Pemeriksaan lokal lulus. Integrasi pusat belum dinyatakan selesai sampai validasi BGN dan BAST.'
}
full(){ preflight; network; vpn; install_agent; reliability; verify; }
# Use explicit status checks for menu actions; do not suppress failures inside functions.
require_commands dpkg dpkg-query apt-get systemctl uname free df awk sed mktemp cp rm mkdir tee cat || exit 1
if (( EUID != 0 )); then require_commands sudo || exit 1; fi
say "BGN CCTV Gateway Installer v$VERSION (komunitas, bukan installer resmi BGN)"
while true; do
 cat <<'MENU'

1. Instalasi lengkap
2. Persiapan Ubuntu & jaringan
3. Instalasi / verifikasi VPN
4. Instalasi CCTV Agent
5. Pengaturan operasional 24/7
6. Verifikasi dan panduan portal
7. Deteksi DVR/NVR dan pengujian jaringan
0. Keluar
MENU
 prompt 'Pilihan: ' choice
 case $choice in
  1) full;;
  2) preflight; network;;
  3) vpn;;
  4) install_agent;;
  5) reliability;;
  6) verify;;
  7) network;;
  0) exit 0;;
  *) warn 'Pilihan tidak valid.';;
 esac
done
