# BGN CCTV Gateway Installer

Wrapper Bash komunitas (tidak resmi), berdasarkan Panduan CCTV SPPG v3.2.1 November 2026. Untuk PC dedicated dengan Ubuntu 24.04 LTS atau lebih baru dan systemd. Tidak menginstal OS dari nol.

## Penggunaan

Jalankan dari terminal pengguna Ubuntu (bukan `sudo bash` agar HOME tetap menunjuk folder pengguna). Script meminta sudo saat diperlukan.

```bash
bash install.sh
```

Untuk mengunduh dari repository dan menjalankannya di terminal Ubuntu:

```bash
curl -fL https://raw.githubusercontent.com/azkal182/bgn-ccctv-gateway-installer/main/install.sh -o install.sh && bash -n install.sh && bash install.sh
```

Perintah tersebut memerlukan `curl` dan Bash yang sudah terpasang. `&&` menghentikan proses jika unduhan atau pemeriksaan sintaks gagal. Installer memerlukan terminal interaktif untuk pertanyaan dan meminta `sudo` saat diperlukan. Isi branch `main` dapat berubah; untuk deployment berulang, ganti `main` dengan SHA commit atau tag yang telah diperiksa. Tinjau file dengan `less install.sh` sebelum menjalankannya jika diperlukan.

Menjalankan `curl -fL https://raw.githubusercontent.com/azkal182/bgn-ccctv-gateway-installer/main/install.sh | bash` juga dapat dilakukan dari terminal interaktif. Namun, Bash dapat mulai mengeksekusi unduhan yang belum lengkap dan tidak ada kesempatan meninjau file terlebih dahulu. Cara unduh lalu jalankan di atas lebih disarankan.

## Dependensi

Ubuntu harus memiliki Bash, `sudo`, `apt`/`dpkg`, systemd, dan utilitas dasar sistem. Untuk perintah unduh di atas, `curl` dan sertifikat CA juga harus tersedia sebelum installer dapat dijalankan; jika belum, pasang dengan `sudo apt update && sudo apt install curl ca-certificates`.

Wrapper memeriksa paket sesuai tahap yang dipilih dan menawarkan pemasangan paket yang belum terpasang: `iproute2`, `iputils-ping`, `curl`, dan `ca-certificates` untuk jaringan/VPN; serta `nmap` dan `python3` untuk deteksi otomatis. Pemasangan memerlukan persetujuan, akses sudo, koneksi internet, dan sumber paket apt yang berfungsi. Jika ditolak atau gagal, tahap terkait berhenti. Utilitas dasar yang hilang dilaporkan untuk diperbaiki terlebih dahulu. Installer resmi BGN dapat memiliki dependensi dan persyaratannya sendiri yang tidak dapat dijamin oleh wrapper.

## Alur

1. Persiapkan Ubuntu, DVR/NVR yang aktif, LAN, internet, Site ID dan email kepala SPPG di SIPHR.
2. Pilih menu 1. Script memeriksa OS, sumber daya, dependensi dan konektivitas lokal.
3. VPN: script mengunduh installer resmi dari `https://vpn-cctv.bgn.go.id/setup-linux`, lalu meminta konfirmasi. Isi identitas langsung saat diminta installer resmi. Verifikasi Tailscale dan ping 10.128.0.3.
4. Agent: login SSO di https://cctv-sipgn.bgn.go.id/sign-in; Pengaturan > Profil; cocokkan ID dan lokasi; unduh script khusus SPPG. Masukkan path lengkap file ke wrapper. Script tidak menjalankan perintah arbitrer yang ditempel dan tidak menyimpan token dalam log. Setelah agent berhasil aktif, konfirmasi penghapusan file asli. Salinan sementara dibersihkan saat keluar normal atau sinyal yang ditangani; tidak dijamin setelah kehilangan listrik mendadak.
5. Pilih pengaturan opsional sleep, autostart, auto-restart. Periksa kesesuaian dengan konfigurasi BGN sebelum mengubah service.
6. Ikuti petunjuk portal untuk NVR, channel, RTSP, ruangan, dan verifikasi. Validasi BGN dan BAST tetap diperlukan.

## Pemulihan dan penggunaan ulang

Jika tahap gagal, script berhenti; jalankan kembali dan pilih tahap terkait. VPN yang dapat menjangkau pusat dan agent yang aktif dapat dilewati setelah operator memastikan identitas SPPG benar. Tidak ada rollback otomatis atas tindakan installer resmi. Jangan melakukan enrollment ulang tanpa alasan; jika identitas keliru atau token kedaluwarsa hubungi BGN.

Untuk auto power-on, atur BIOS Restore AC Power Loss = Power On. Uji setelah shutdown normal, putuskan dan kembalikan daya; cek service dan portal setelah boot. Pengaturan BIOS, UPS, pemasangan Ubuntu dan konfigurasi portal tidak diotomasi. Jangan mematikan firewall atau membuka port DVR ke internet.

Untuk membatalkan pengaturan tambahan yang dibuat wrapper (sesuaikan nama service):

```bash
sudo systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target
sudo rm /etc/systemd/system/onvif-agent.service.d/90-bgn-gateway-recovery.conf
sudo systemctl daemon-reload
sudo systemctl restart onvif-agent
```

Unmask hanya jika target sebelumnya tidak dimask oleh administrator. Jangan hapus override yang bukan dibuat wrapper. Autostart tidak dibatalkan otomatis karena dapat diperlukan BGN.

## Keamanan dan batasan

- Jangan commit installer khusus SPPG, secret, screenshot, atau log sensitif. `.gitignore` adalah perlindungan tambahan, bukan jaminan.
- Installer resmi berjalan sebagai root. Pastikan sumber resmi dan tinjau skrip sebelum menjalankan. Pemeriksaan sintaks bukan audit keamanan atau autentikasi kriptografis.
- Nama service pada dokumen tidak konsisten (hal. 50/53 dan 56); wrapper mendeteksi `onvif-agent.service` dan `cctv-agent.service`.
- Ping sukses bukan bukti seluruh stream berjalan. Target BGN adalah 0% packet loss; tinjau hasil ping. Status lokal bukan penerimaan pusat.
- Tidak ada API provisioning portal yang didokumentasikan; tidak mengotomasi SSO atau menyimpan kredensial DVR.
- Belum diuji terhadap Ubuntu fisik, VPN atau portal produksi BGN. Uji awal pada satu gateway sebelum deployment luas.

## Pemeriksaan akhir (panduan hal. 80)

- [ ] DVR/CCTV aktif merekam
- [ ] Ubuntu stabil dan internet aktif
- [ ] Ping DVR 0% loss
- [ ] Kredensial DVR valid dan aman
- [ ] VPN aktif, ping server pusat berhasil
- [ ] Agent aktif dan live feed pusat jernih (validasi BGN)
- [ ] Playback berhasil
- [ ] Kabel dan catu daya rapi dan aman

BAST ditandatangani teknisi dan Kepala SPPG, memuat ID SPPG, serial gateway, jumlah dan status kamera, IP DVR dan VPN, serta checklist. Hubungi 081110008008 atau saluran_integrasicctv@bgn.go.id sesuai panduan.

## Deteksi DVR/NVR lintas merek (v1.1.0)

Menu 1, 2 dan 7 menyediakan deteksi otomatis atau input manual. Pilih interface jaringan lokal; scan TCP dibatasi maksimal satu /24 (jaringan lebih besar dipersempit ke /24 alamat interface). Instalasi nmap dan python3 memerlukan persetujuan. Kandidat ditampilkan berdasarkan port yang terbuka, bukan identifikasi merek atau konfirmasi bahwa perangkat adalah DVR. Port HTTP/HTTPS juga dapat menemukan router, printer atau perangkat lain. Perangkat dengan port custom, jaringan terisolasi atau segmen lain mungkin tidak terdeteksi. Tidak ada percobaan login atau password.

Pilih satu atau beberapa nomor dipisahkan koma (misalnya `1,3`), atau input satu/beberapa IP manual. Duplikat diabaikan; setiap IP diping. Daftar dipakai sebagai referensi konfigurasi portal selama sesi berjalan, tidak disimpan permanen dan tidak dikirim ke BGN oleh wrapper. DVR tetap harus didaftarkan dan divalidasi di portal. Scan hanya jaringan yang Anda berwenang kelola.

Versi ini telah diperiksa dengan `bash -n` dan fixture parser scan; belum diuji dengan DVR/NVR atau jaringan produksi.
