<img src="design/AppIcon.svg" width="128" alt="Havus app icon">

# Havus

**A lightweight, open-source Mac cleaner that minds its own business.**

Havus (a playful twist on *hapus*, Indonesian for "delete") cleans caches, logs and developer junk, uninstalls apps together with their leftovers, finds large files you rarely open, shows which folders take up the most space, and turns off programs that start on their own. Everything runs locally on your Mac: no account, no ads, and your files never leave it.

The app speaks casual Indonesian and English, following your Mac's language. [Ringkasan dalam Bahasa Indonesia ada di bawah.](#bahasa-indonesia)

> [!WARNING]
> Havus is in early development. Everything goes to the Trash first, but please review before you clean.

## Features

| Feature | What it covers |
|---|---|
| **System junk** (*Sampah Sistem*) | App caches and logs, Mail attachments you opened, iPhone/iPad update files, Trash contents |
| **Developer junk** (*Sampah Developer*) | Xcode (DerivedData, Archives, Device Support, Previews), Simulator caches, Homebrew, npm, Yarn, pnpm, CocoaPods, SwiftPM, pip, Go, Gradle, Bun, Cargo |
| **Project Cleanup** (*Sisa Proyek*) | Choose a local projects folder to review npm `node_modules`, Next.js `.next/cache`, SwiftPM `.build/out` and Cargo `target`. Nothing starts selected. Recent activity blocks selection for seven days. Check for manual edits before moving a folder to the Trash |
| **Browser privacy** (*Privasi Browser*) | Review and clear caches for Safari, Chrome, Firefox, Edge, Brave and Arc. Nothing starts selected. Quit the browser first. For history, cookies and site data, Havus shows the steps and opens the browser for you |
| **Old Installers** (*Sisa Installer*) | Review DMG, PKG, MPKG and XIP files directly in Downloads. Starts at 30 days, with nothing selected. Check the files in Finder first: a disk image can hold personal files. Mounted or unverified DMGs can't be selected here |
| **Uninstaller** (*Hapus Aplikasi*) | Removes an app together with its leftovers, or only the leftovers to "reset" it |
| **Large & old files** (*File Gede & Lama*) | Finds big, rarely opened files using the Spotlight index, so it's fast. Use the arrow keys to highlight a file, Space for Quick Look, Return to select or deselect it, and ⌘Return to review your selection |
| **Duplicate files** (*File Kembar*) | Compare file contents across local folders, preview copies with Quick Look and choose which ones to move to the Trash. At least one copy stays. File sizes are not a promise of space saved: APFS clones can share blocks |
| **Disk map** (*Peta Disk*) | Shows which folders in your home folder take up the most space, biggest first. Click a folder to look inside. It opens with your last scan. **Insights** groups your home folder by location and estimates how much of the volume’s used space the scan didn’t cover. **Changes** compares the last two scans, largest changes first. Only the latest map stays on your Mac between launches unless you opt to keep the previous one too. The map may include names and sizes of excluded items. Nothing is removed here |
| **Cleanup history** (*Riwayat Pembersihan*) | Optional, off by default. Keeps the last 50 cleanup summaries locally, with counts and sizes but no file names or paths. Clearing the history leaves the Trash alone |
| **Startup items** (*Jalan Otomatis*) | Lists the launch agents in your Library with the app each belongs to. Turn one off, or move it to the Trash |

## Finding your way around

Overview and the sidebar use the same groups. **Scan Junk** checks System Junk and Developer Junk only. Browser Privacy, Old Installers and Project Cleanup each need a separate scan. **Storage** groups Disk Map, Large & Old Files and Duplicate Files. **Resume Review** takes you back to pending selections. A mixed junk selection offers two separate actions: move ordinary items to the Trash or review permanent deletion. **Review Entire Trash** includes older items, not just the last cleanup. You can open any tool from the **Go** menu, even when the sidebar is hidden. Use **⌘[** and **⌘]** to go back and forward between pages, and **⌘1** for Overview.

## Principles

- **Safety first.** Every item is previewed and selectable. Everything goes to the Trash, except when you explicitly empty the Trash.
- **Only touches what it knows.** Cleanup locations come from an auditable rule list ([`JunkRule+Catalog.swift`](Packages/HavusCore/Sources/HavusCore/Junk/JunkRule+Catalog.swift)), and every deletion is checked again by `PathGuard`.
- **Leaves alone what you protect.** Files and folders on your exclusion list (**Settings → Exclusions**, or right-click a result) never show up in cleanup results, and `PathGuard` refuses to remove them or any folder that holds them.
- **Private.** No account, no ads, no analytics. Havus goes online for one thing only: once a day it asks havus.web.id whether a newer version is out, and the site counts these checks to know how many Macs use Havus. A check names Havus's and macOS's versions, the day, and whether it's the install's first counted check ever, of the week or of the month. Havus makes no ID and sends no name; the site looks up the country from the address, then forgets the address and keeps only daily counts ([details](docs/architecture.md#update-check)). To stop it, turn off **Havus → Check for Updates Automatically**. What Havus keeps, such as your last disk map, stays on your Mac.
- **Lightweight.** Native Swift + SwiftUI with zero third-party dependencies. Version 0.1.0: 1.5 MB app, about 34 MB of memory when idle.

## Requirements

**Starting with the next release after 0.7.0, Havus requires macOS 26 Tahoe or later and a Mac with Apple silicon (arm64).** Both requirements apply, even if an Intel Mac can run Tahoe.

[Havus 0.7.0](../../releases/tag/v0.7.0) is the last universal build for Intel Macs and for Apple silicon Macs running macOS 14 Sonoma or 15 Sequoia. If your Mac doesn’t meet the new requirements, keep that version instead of installing a newer one. Only the latest release receives [security fixes](SECURITY.md).

## Language

Havus speaks Indonesian and English. It uses whichever of the two comes first in your preferred languages (**System Settings → General → Language & Region**), and Indonesian when neither is on the list. To choose a language for Havus alone, click **+** under **Applications** in the same pane.

## Installation

### From GitHub Releases

Havus releases aren't notarized by Apple yet, so macOS blocks the app the first time you open it.

1. Download `Havus-x.y.z.zip` and `Havus-x.y.z.zip.sha256` from [Releases](../../releases) and verify the checksum:

   ```sh
   shasum -a 256 -c Havus-x.y.z.zip.sha256
   ```

2. Unzip it and move `Havus.app` to your **Applications** folder.
3. Open Havus. If macOS blocks it, go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.

Every release since 0.3.0 is signed with the same Havus certificate. To check a copy, run `codesign -d -r- /Applications/Havus.app`: the output ends with `certificate leaf = H"9e4a60cb751d37f504f5290a9ead326f31e739b5"`.

### Updating

Havus can't install updates by itself yet, but it tells you when there's a new version: once a day it asks havus.web.id, unless you turn off **Havus → Check for Updates Automatically** in the menu bar. **Havus → Check for Updates…** checks right away. When a new version is out, Havus links to [what's new](https://havus.web.id/en/changelog/), and [havus.web.id/en/update](https://havus.web.id/en/update/) has the steps to install it. Since 0.3.0, Full Disk Access stays on when you update.

### Build from source

Requires Xcode 26 or later on an Apple silicon Mac running macOS 26 or later.

```sh
git clone https://github.com/Nyetokid/Havus.git
cd Havus
make run
```

## Full Disk Access

macOS protects some locations (the Trash, Mail attachments, other apps' data). For a complete scan, open **System Settings → Privacy & Security → Full Disk Access** and turn on Havus. Without it, Havus still works but skips those locations.

> [!NOTE]
> Since 0.3.0, every release is signed with the same certificate, so macOS keeps this permission when you update. Coming from 0.2.0 or earlier, turn it on one more time.

## Roadmap

Everything Havus does today is free and will stay free. An optional paid tier may come later, but safety features, such as the exclusion list, will always be free.

Each open item has its own issue, where you can follow progress, share ideas or offer to help. The [roadmap label](https://github.com/Nyetokid/Havus/issues?q=label%3Aroadmap) lists them all.

- [ ] Login items and launch agents manager: [#18](https://github.com/Nyetokid/Havus/issues/18) (your own launch agents are done; system-wide ones need root)
- [ ] Maintenance tasks that need root (`SMAppService` + XPC helper): [#19](https://github.com/Nyetokid/Havus/issues/19)
- [ ] Browser privacy cleanup: [#20](https://github.com/Nyetokid/Havus/issues/20) (cache cleanup is available; history, cookies and site data are managed in the browser)
- [ ] Notarization and Homebrew Cask: [#23](https://github.com/Nyetokid/Havus/issues/23)
- [x] App icon
- [x] New version notifications (once a day)
- [x] Exclusion list (files and folders Havus never touches)
- [x] English UI, following your Mac's language
- [x] Disk map: which folders take up the most space

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Most wanted: new cleanup rules (with evidence that they're safe), bug reports, and design feedback. Technical background lives in [docs/](docs/).

Issues and pull requests in English are preferred; Bahasa Indonesia is welcome too.

## Security

Found a vulnerability? Please don't open a public issue. See [SECURITY.md](SECURITY.md).

## License

Copyright © 2026 Debi Kurnia. Havus's code is released under the [GNU General Public License, version 3 only](LICENSE) (GPL-3.0-only). The Havus name and app icon aren't covered by the GPL; see [TRADEMARKS.md](TRADEMARKS.md).

---

## Bahasa Indonesia

**Mulai rilis berikutnya setelah 0.7.0, Havus membutuhkan macOS 26 Tahoe atau lebih baru dan Mac dengan Apple silicon (arm64).** Keduanya wajib. Kalau Mac kamu memakai Intel atau masih menjalankan macOS 14 Sonoma atau 15 Sequoia, gunakan [Havus 0.7.0](../../releases/tag/v0.7.0), versi universal terakhir. Hanya rilis terbaru yang menerima [perbaikan keamanan](SECURITY.md).

**Havus** (plesetan dari kata *hapus*) adalah pembersih Mac yang ringan, open source, dan nggak kepo. Havus bantu kamu bersihin cache, log, sisa build developer, aplikasi beserta file sisanya, nemuin file gede yang jarang dibuka, nunjukin folder mana yang paling makan tempat, sampai matiin program yang jalan otomatis. Semuanya jalan lokal di Mac kamu, tanpa akun dan iklan, dan file kamu nggak pernah keluar dari Mac kamu. Semua yang dihapus masuk Tong Sampah dulu, jadi masih bisa dibalikin. Ada file atau folder yang nggak boleh dibersihkan? Masukin ke **Pengaturan → Pengecualian**, atau klik kanan item di hasil pindai. Peta Disk tetap bisa menghitung dan menyimpan nama serta ukuran item tersebut.

**Navigasi:** Pakai ⌘[ untuk balik ke halaman sebelumnya, ⌘] untuk maju, dan ⌘1 untuk kembali ke Ringkasan. **Pindai Sampah** cuma mengecek Sampah Sistem dan Sampah Developer. Privasi Browser, Sisa Installer, dan Sisa Proyek dipindai terpisah.

**Privasi Browser:** Keluar dari browser pakai ⌘Q, lalu pilih cache yang mau dipindah ke Tong Sampah. Cache Safari butuh Akses Disk Penuh. Buat riwayat, cookie, dan data situs, ikuti panduan di Havus dan pilih datanya langsung di browser. Menghapus cookie bisa bikin kamu keluar dari akun.

**Sisa Proyek:** Pilih folder proyek lokal buat ngecek dependensi npm, cache Next.js, dan hasil build SwiftPM atau Cargo. Aktivitas dalam tujuh hari terakhir bikin folder nggak bisa dipilih. Cek perubahan manual dulu sebelum memindahkannya ke Tong Sampah. Nanti kamu mungkin perlu pasang ulang dependensi atau build ulang.

**Sisa Installer:** Cek file DMG, PKG, MPKG, dan XIP langsung di Unduhan. Awalnya yang tampil cuma file berumur minimal 30 hari, tanpa ada yang dipilih. Cek dulu di Finder karena DMG bisa berisi data pribadi. DMG yang lagi dipakai atau statusnya nggak diketahui nggak bisa dipilih di sini.

**File Kembar:** Pilih satu atau beberapa folder lokal untuk mencari file dengan isi yang sama. Cek lewat Lihat Sekilas, lalu centang salinan yang mau dipindah ke Tong Sampah. Minimal satu salinan tetap disimpan. Ukuran file belum tentu sama dengan ruang yang bisa dikosongkan karena file di APFS bisa berbagi ruang.

**Peta Disk → Rincian:** Lihat pemakaian ruang per kategori, lalu buka kategori untuk mengecek lokasi yang dihitung. Angka **Belum terpetakan** adalah perkiraan selisih antara pemakaian volume dan hasil pindai folder home, bukan jumlah sampah yang bisa dihapus.

**Peta Disk → Perubahan:** Setelah dua kali pindai, kamu bisa lihat file dan folder mana yang membesar atau mengecil. Mau lihat perbandingannya lagi setelah Havus ditutup? Nyalain **Simpan peta sebelumnya di Mac ini**. Kalau nggak, cuma peta terbaru yang disimpan.

**Riwayat Pembersihan:** Kalau kamu nyalain, Havus menyimpan 50 ringkasan terakhir di Mac ini tanpa nama file atau lokasi. Menghapus riwayat nggak mengosongkan Tong Sampah. Untuk memulihkan file yang masih ada di sana, klik kanan file di Finder lalu pilih **Kembalikan**.

**Bahasa:** Havus bisa bahasa Indonesia dan Inggris, dan ngikutin bahasa yang duluan di daftar **System Settings → General → Language & Region**. Mac kamu pakai bahasa Inggris, tapi mau Havus tetap bahasa Indonesia? Di halaman yang sama, klik **+** di bagian **Applications**, pilih Havus, lalu pilih Bahasa Indonesia.

**Cara install:** unduh `Havus-x.y.z.zip` dari halaman [Releases](../../releases), ekstrak, lalu pindahin `Havus.app` ke folder **Applications**. Karena belum di-notarize Apple, waktu pertama kali dibuka kamu perlu ke **System Settings → Privacy & Security**, lalu klik **Open Anyway**. Biar hasil scan lengkap, nyalain Havus di **Privacy & Security → Full Disk Access**. Mulai versi 0.3.0, izin ini tetap nyala walaupun Havus di-update.

**Cara update:** Havus belum bisa pasang update sendiri, tapi ngabarin kalau ada versi baru: sehari sekali Havus nanya ke havus.web.id. Ceknya ikut dihitung biar ketahuan berapa Mac yang pakai Havus, tanpa ID: yang dikirim cuma versi Havus dan macOS, tanggalnya, dan apakah ini cek pertama di minggu atau bulan itu. Mau matiin? Lewat menu **Havus → Cek Versi Baru Otomatis**. Langkah update-nya ada di [havus.web.id/update](https://havus.web.id/update/).

Semua fitur yang ada sekarang gratis dan bakal tetap gratis. Nanti mungkin ada fitur tambahan berbayar, tapi fitur keamanan selalu gratis.

Mau lapor bug atau kasih ide? Boleh pakai Bahasa Indonesia di [Issues](../../issues).
