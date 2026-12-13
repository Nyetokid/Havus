import SwiftUI

/// One ordering for the sidebar, Overview and the Go menu. Only the first group participates in Scan Junk.
enum ToolSection: CaseIterable, Identifiable {
    case junk, separate, storage, manage

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .junk: "Bersihin"
        case .separate: "Pindai terpisah"
        case .storage: "Penyimpanan"
        case .manage: "Kelola"
        }
    }

    var items: [SidebarItem] {
        switch self {
        case .junk: [.systemJunk, .developerJunk]
        case .separate: [.browserPrivacy, .installers, .projects]
        case .storage: [.diskUsage, .largeFiles, .duplicates]
        case .manage: [.uninstaller, .startupItems, .history]
        }
    }
}

enum SidebarItem: String, CaseIterable, Identifiable, Hashable, Codable {
    case overview, systemJunk, developerJunk, projects, browserPrivacy, installers
    case uninstaller, largeFiles, duplicates, diskUsage, startupItems, history
    /// Not a row in the list: the card at the foot of the sidebar opens it.
    case about

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Ringkasan"
        case .systemJunk: "Sampah Sistem"
        case .developerJunk: "Sampah Developer"
        case .projects: "Sisa Proyek"
        case .browserPrivacy: "Privasi Browser"
        case .installers: "Sisa Installer"
        case .uninstaller: "Hapus Aplikasi"
        case .largeFiles: "File Gede & Lama"
        case .duplicates: "File Kembar"
        case .diskUsage: "Peta Disk"
        case .startupItems: "Jalan Otomatis"
        case .history: "Riwayat Pembersihan"
        case .about: "Tentang Havus"
        }
    }

    /// One line under the title in the toolbar, so no period at the end.
    var subtitle: LocalizedStringKey {
        switch self {
        case .overview: "Kondisi Mac kamu sekarang"
        case .systemJunk: "Cache, log, dan sisa file yang aman dibuang"
        case .developerJunk: "Sisa build dan cache tool ngoding yang bisa dibikin ulang"
        case .projects: "Dependensi dan hasil build per proyek"
        case .browserPrivacy: "Cache per profil dan panduan hapus data penelusuran"
        case .installers: "Cek file DMG, PKG, MPKG, dan XIP di Unduhan"
        case .uninstaller: "Buang aplikasi sekalian sama file sisanya"
        case .largeFiles: "File yang makan tempat tapi jarang kamu buka"
        case .duplicates: "Cari file dengan isi yang sama meski namanya beda"
        case .diskUsage: "Folder mana yang paling makan tempat"
        case .startupItems: "Program yang jalan sendiri di belakang layar"
        case .history: "Ringkasan pembersihan di Mac ini"
        case .about: "Versi, janji, dan tautan Havus"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .systemJunk: "sparkles"
        case .developerJunk: "hammer"
        case .projects: "folder.badge.gearshape"
        case .browserPrivacy: "globe"
        case .installers: "shippingbox"
        case .uninstaller: "xmark.app"
        case .largeFiles: "doc.text.magnifyingglass"
        case .duplicates: "doc.on.doc"
        case .diskUsage: "chart.pie"
        case .startupItems: "power"
        case .history: "clock.arrow.circlepath"
        case .about: "info.circle"
        }
    }
}
