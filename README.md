<img src="design/AppIcon.svg" width="128" alt="Havus app icon">

# Havus

**A lightweight Mac cleaner that minds its own business.**

Havus (a playful twist on *hapus*, Indonesian for “delete”) helps you see where your storage goes, review files and caches, remove apps and manage programs that start automatically. Scans and cleanup run locally. No account, ads or third-party SDKs.

[Download a release](https://github.com/Nyetokid/Havus/releases/latest) · [What's changed](https://havus.web.id/en/changelog/) · [Report a problem](https://github.com/Nyetokid/Havus/issues/new/choose) · [Bahasa Indonesia](#bahasa-indonesia)

> [!IMPORTANT]
> **Havus has moved to closed-source development.**
>
> [Havus 0.8.0](https://github.com/Nyetokid/Havus/tree/v0.8.0) is the final open-source release. Havus is still actively developed and free to use. Existing features, including all safety features, will stay free.
>
> You can still download official releases, read the documentation, report bugs and suggest features here. Previously published code remains available under its [original licenses](#license).

## Releases and source

> [!IMPORTANT]
> **Check your Mac before updating.** The source on `main` and releases after 0.7.0 require **macOS 26 Tahoe or later on Apple silicon**. [Havus 0.7.0](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0) is the last universal build for Intel and Apple silicon, with a minimum of macOS 14 Sonoma. An update notification alone doesn't establish compatibility. Only the latest release gets [security fixes](SECURITY.md).

Download `Havus-x.y.z.zip` and its checksum from [GitHub Releases](https://github.com/Nyetokid/Havus/releases). GitHub's automatic “Source code” archives contain this public repository, not the source of later builds. The app code here and the feature guide below describe [0.8.0](https://github.com/Nyetokid/Havus/tree/v0.8.0). See the [release notes](https://havus.web.id/en/changelog/) for each version.

## Features

Overview, the sidebar and the **Go** menu use the same groups. **Scan Junk** starts only the two scans under **Clean Up**. It never starts a removal.

| Group | Tool | What to expect |
|---|---|---|
| Clean Up | **System Junk** (*Sampah Sistem*) | Review app caches, logs, opened Mail attachments, iPhone/iPad update files and Trash contents. Permanent deletion requires a separate decision. |
| Clean Up | **Developer Junk** (*Sampah Developer*) | Review Xcode and Simulator data, Homebrew, npm, Yarn, pnpm, CocoaPods, SwiftPM, pip, Go, Gradle, Bun and Cargo caches. Inspect archives before removing them. |
| Scan Separately | **Browser Privacy** (*Privasi Browser*) | Quit the browser to review caches. Chrome, Edge, Brave and Arc can also offer browsing and download history, cookies and website-only IndexedDB. In Firefox, review form and search history separately from cookies. For Safari, review caches by WebKit store ID. Use Safari itself for history, cookies and site data. |
| Scan Separately | **Old Installers** (*Sisa Installer*) | Review DMG, PKG, MPKG and XIP files directly in Downloads. The default minimum age is 30 days. A disk image can hold personal files. Mounted DMGs and those whose status can't be checked are blocked. |
| Scan Separately | **Project Cleanup** (*Sisa Proyek*) | Choose a local folder to review npm `node_modules`, Next.js `.next/cache`, SwiftPM `.build/out` and Cargo `target`. Check for manual edits. Activity in the last seven days blocks selection. |
| Storage | **Disk Map** (*Peta Disk*) | Explore your home folder without deleting anything. **Changes** compares two scans; **Insights** groups measured space by location. Unmapped space is not a cleanup target. |
| Storage | **Large & Old Files** (*File Gede & Lama*) | Filter by size and last use. Use ↑/↓ to highlight, Space for Quick Look, Return to select or deselect, and ⌘Return to review. |
| Storage | **Duplicate Files** (*File Kembar*) | Compare contents across local folders. Expand a pair to see both paths. At least one copy must remain. APFS files can share space, so file size is not guaranteed savings. |
| Manage | **Uninstaller** (*Hapus Aplikasi*) | Move an app and selected leftovers to the Trash. Resetting keeps the app but can remove selected data and settings. If the app can't be moved, Havus stops before removing its data. |
| Manage | **Startup Items** (*Jalan Otomatis*) | Inspect your own `~/Library/LaunchAgents`, turn an agent off or on, or move its file to the Trash. Use System Settings for other login items. |
| Manage | **Cleanup History** (*Riwayat Pembersihan*) | Off by default. Keeps up to 50 summaries locally, without file names or paths. Clearing history does not empty the Trash. |

Use **⌘[** and **⌘]** to go back and forward between pages, and **⌘1** for Overview. **Resume Review** returns to explicit selections in supported tools. **Select Again** marks a failed item for another review; it does not move it.

## Before you clean

- **Review first.** Some junk and matching app leftovers start checked. Browser data, installer files, project artifacts and duplicates do not. In System Junk you can move ordinary items without deleting anything already in the Trash.
- **Trash is not free space.** In Finder, open the Trash, right-click an item and choose **Put Back** while it is still there. **Review Entire Trash** can include older files, not just your last cleanup. Confirming permanent deletion cannot be undone.
- **Exclusions protect against removal.** Add paths in **Settings → Exclusions** or from a supported result's context menu. Havus also blocks removal of folders that contain protected items. Disk Map still counts excluded items and can store their names and sizes. An excluded app may remain listed, with its bundle protected.
- **Full Disk Access is optional.** Without it, some locations such as the Trash, Mail attachments and Safari caches may be unavailable. To grant it later, open **System Settings → Privacy & Security → Full Disk Access**, enable Havus and rescan. The permission does not override exclusions or guarantee every location is readable.

## Privacy and updates

Disk Map saves its latest map locally, including retained names and sizes. **Keep the previous map on this Mac** optionally stores a second map. This is independent of Cleanup History. Neither the maps nor scan results are sent with update checks.

On first launch choose **Check Manually** or **Turn On Automatic Checks**. Change this in **Settings → General**. Havus checks `havus.web.id`, not the GitHub API. With automatic checks enabled, the site counts a check at most once per UTC day using the app version, macOS major/minor version, date and first-check flags. Havus creates no device ID. A manual check with automatic checks off, or after the daily count, only asks for the latest version. See the [request details](docs/architecture.md#update-check).

Havus does not install updates. **Havus → Check for Updates…** checks immediately. Read the [changelog](https://havus.web.id/en/changelog/) and [update steps](https://havus.web.id/en/update/) before replacing the app. **Help → Report a Problem…** opens GitHub or email; review any diagnostic files before attaching them yourself.

## Requirements

For 0.8.0: Apple silicon (`arm64`), macOS 26.0 or later. To build from source, use Xcode 26+ with Swift 6.2+ in a native arm64 terminal. For older Macs, see [Releases and source](#releases-and-source) and the [0.7.0 release](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0).

## Installation

### From GitHub Releases

1. Pick a [compatible release](https://github.com/Nyetokid/Havus/releases). Download `Havus-x.y.z.zip` and `Havus-x.y.z.zip.sha256` into the same folder. Substitute the actual version and verify the checksum there:

   ```sh
   shasum -a 256 -c Havus-x.y.z.zip.sha256
   ```

2. If verification succeeds, unzip the archive and move `Havus.app` to **Applications**.
3. The self-signed builds are not notarized by Apple. If macOS blocks the verified app on first launch, go to **System Settings → Privacy & Security → Open Anyway**.

Releases since 0.3.0 use a consistent Havus signing certificate to preserve Full Disk Access across updates. To check the expected signing identity, see [Release signing certificate](docs/maintainer.md#release-signing-certificate).

### Build the 0.8.0 source archive

```sh
git clone --branch v0.8.0 https://github.com/Nyetokid/Havus.git
cd Havus
make run
```

This launches **Havus Debug**, with separate settings and permissions. By default, it identifies itself as a development build. A manual version check shows the latest public release without comparing it to the local build placeholder. See the [0.8.0 build guide](https://github.com/Nyetokid/Havus/blob/v0.8.0/CONTRIBUTING.md) for setup and testing.

## Language

Havus uses the first of Indonesian and English in your preferred languages, falling back to Indonesian. To choose a language just for Havus, add it under **System Settings → General → Language & Region → Applications**.

## Roadmap

The [open roadmap issues](https://github.com/Nyetokid/Havus/issues?q=is%3Aissue+is%3Aopen+label%3Aroadmap) track proposals, not promises for the next release. Check the implementation and release notes before treating an older issue description as current.

- [#18](https://github.com/Nyetokid/Havus/issues/18): Startup Items already handles the user's launch agents. System-wide management is separate work.
- [#19](https://github.com/Nyetokid/Havus/issues/19): privileged maintenance is proposed, not implemented. It depends on [#23](https://github.com/Nyetokid/Havus/issues/23), Developer ID signing and notarization. Homebrew Cask is also tracked there.
- [#20](https://github.com/Nyetokid/Havus/issues/20): 0.7.0 shipped cache cleanup. The [additional choices](docs/architecture.md#browser-privacy) in 0.8.0 cover whole local stores only. Use the browser for shared databases, other site data, individual websites or a date range.

## Contributing

[Report bugs or suggest features](CONTRIBUTING.md) in English or Bahasa Indonesia. We no longer accept pull requests for app code.

## Security

Report security issues privately as described in [SECURITY.md](SECURITY.md), not in a public issue.

## License

Copyright © 2026 Debi Kurnia. Earlier releases keep their original licenses: [MIT through 0.5.0](https://github.com/Nyetokid/Havus/blob/v0.5.0/LICENSE) and [GNU GPL v3.0 only](LICENSE) for 0.6.0 through 0.8.0. Later official builds are closed source and [free to use](APP-LICENSE.md). See [TRADEMARKS.md](TRADEMARKS.md) for the name and icon.

---

## Bahasa Indonesia

**Havus** membantu kamu melihat pemakaian penyimpanan Mac, meninjau file yang bisa dipindahkan, menghapus aplikasi beserta sisanya, dan mengatur program yang berjalan otomatis. Pemindaian dan pembersihan berjalan di Mac kamu.

> [!IMPORTANT]
> **Pengembangan Havus kini beralih ke closed source.**
>
> [Havus 0.8.0](https://github.com/Nyetokid/Havus/tree/v0.8.0) adalah versi open source terakhir. Havus masih aktif dikembangkan dan [gratis digunakan](APP-LICENSE.md). Semua fitur yang sudah ada, termasuk fitur keamanan, akan tetap gratis.
>
> Di sini kamu tetap bisa mengunduh rilis resmi, membaca dokumentasi, melaporkan bug, dan mengusulkan fitur. Kode lama tetap tersedia dengan lisensi aslinya: [MIT sampai 0.5.0](https://github.com/Nyetokid/Havus/blob/v0.5.0/LICENSE) dan [GPL v3.0](LICENSE) untuk 0.6.0 sampai 0.8.0.

**Sebelum mengunduh:** rilis setelah 0.7.0 membutuhkan **macOS 26 Tahoe atau lebih baru dan Apple silicon**. Kalau Mac kamu memakai Intel atau masih menjalankan macOS 14 atau 15, [0.7.0](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0) adalah versi universal terakhir. Hanya rilis terbaru yang mendapat [perbaikan keamanan](SECURITY.md). Cek [catatan rilis](https://havus.web.id/changelog/) sebelum mengunduh.

**Yang ada di 0.7.0:** Privasi Browser sudah bisa membersihkan cache per profil. Keluar dari browser dengan ⌘Q dulu. Riwayat, cookie, dan data situs tetap dikelola di browser. Riwayat Pembersihan opsional menyimpan maksimal 50 ringkasan tanpa nama atau lokasi file.

**Yang baru di [0.8.0](CHANGELOG.md#080---2026-12-14):**

- **Privasi Browser** bisa menawarkan riwayat penelusuran dan unduhan, cookie, dan data situs (IndexedDB) di Chrome, Edge, Brave, dan Arc. Di Firefox, kamu bisa memilih riwayat formulir dan pencarian secara terpisah dari cookie. Di Safari, hanya cache yang bisa dipilih. Cache tambahan ditandai dengan ID WebKit, bukan nama profil. Menghapus cookie bisa membuat kamu keluar dari akun. Data offline bisa hilang.
- **Sisa Installer** memeriksa file DMG, PKG, MPKG, dan XIP langsung di Unduhan. **Sisa Proyek** memeriksa dependensi npm, cache Next.js, dan hasil kompilasi SwiftPM atau Cargo di folder pilihanmu. Keduanya mulai tanpa pilihan otomatis.
- **File Kembar** membandingkan isi file, bukan namanya. Minimal satu salinan tetap disimpan. **Peta Disk → Perubahan** membandingkan dua pemindaian. **Rincian** menjelaskan pemakaian per kategori. Ruang yang belum terpetakan bukan berarti sampah.
- **Navigasi:** ⌘[ untuk kembali, ⌘] untuk maju, ⌘1 untuk Ringkasan. **Pindai Sampah** cuma memeriksa Sampah Sistem dan Sampah Developer. Privasi Browser, Sisa Installer, dan Sisa Proyek dipindai terpisah.
- Memindahkan file biasa dan menghapus isi Tong Sampah secara permanen adalah dua keputusan terpisah. **Tinjau seluruh Tong Sampah** juga bisa mencakup file lama. Untuk memulihkan file yang masih ada, klik kanan di Tong Sampah lewat Finder dan pilih **Kembalikan**. Riwayat bukan tombol urungkan.

**Pengecualian:** tambahkan file atau folder di **Pengaturan → Pengecualian**. Item itu dilindungi dari penghapusan, tetapi Peta Disk tetap bisa menghitung dan menyimpan nama serta ukurannya di Mac. Peta terbaru disimpan otomatis; menyimpan peta sebelumnya bersifat opsional dan terpisah dari Riwayat Pembersihan.

**Instalasi:** unduh ZIP yang sesuai dan berkas `.sha256` dari [Releases](https://github.com/Nyetokid/Havus/releases). [Periksa checksum](#from-github-releases) sebelum mengekstrak ZIP dan memindahkan Havus ke Aplikasi. Kalau macOS memblokir aplikasi yang sudah diverifikasi, buka **Pengaturan Sistem → Privasi & Keamanan → Buka Saja**. Akses Disk Penuh opsional; tanpa izin ini beberapa lokasi bisa dilewati.

**Pembaruan:** pilih **Cek manual aja** atau **Nyalain cek otomatis** saat pertama membuka Havus. Pengaturan ini bisa diubah di **Pengaturan → Umum**. Cek otomatis ke havus.web.id dihitung tanpa ID perangkat, paling banyak sekali per hari UTC. Havus hanya memberi tahu, bukan memasang pembaruan. Periksa syarat Mac sebelum mengikuti [panduan pembaruan](https://havus.web.id/update/).

**Bahasa:** Havus mengikuti urutan bahasa Indonesia dan Inggris di pengaturan Mac. Untuk memilih bahasa khusus Havus, tambahkan Havus di **Pengaturan Sistem → Umum → Bahasa & Wilayah → Aplikasi**.

Laporkan bug biasa atau usulan di [Issues](https://github.com/Nyetokid/Havus/issues). Untuk masalah keamanan, ikuti [panduan pelaporan privat](SECURITY.md).
