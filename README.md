# Microsoft Store App Manager

<p align="center">
  <strong>A single-file WPF & CLI desktop manager for Microsoft Store packages, installed UWP/MSIX apps, and Winget — built in PowerShell 5.1+ with zero external dependencies.</strong>
</p>

<p align="center">
  <a href="https://github.com/gglemas/Microsoft_Store_App_Manager/releases/latest">
    <img src="https://img.shields.io/github/v/release/gglemas/Microsoft_Store_App_Manager?style=for-the-badge&color=00A4EF" alt="Latest Release"/>
  </a>
  <img src="https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=for-the-badge&logo=windows" alt="Windows 10/11"/>
  <img src="https://img.shields.io/badge/Runtime-PowerShell%205.1%2B%20%2F%20WPF-5391FE?style=for-the-badge&logo=powershell" alt="PowerShell 5.1+ / WPF"/>
  <img src="https://img.shields.io/badge/Languages-EN%20%7C%20TR-7FBA00?style=for-the-badge" alt="English and Turkish"/>
</p>

<p align="center">
  <img src="assets/screenshots/01-get-packages.png" alt="Get Packages — Microsoft Store App Manager v2.3.3" width="840"/>
</p>

---

## Overview

**Microsoft Store App Manager** lets you fetch direct `.appx` / `.msix` / `.appxbundle` / `.msixbundle` installers and their dependencies from the Microsoft Store (even without opening the Store app), check installed UWP apps for Store updates, manage Winget packages with real-time download telemetry, and run automated operations from the CLI — all packaged inside a single portable `.cmd` file.

---

## Screenshots

### Get Packages (Store Fetch & Dependencies)
Search the built-in catalog (**293 popular apps**) or paste a Store link, Product ID (`9N...` / `XP...`), or `PackageFamilyName`. Filter strictly by architecture (`x64`, `x86`, `ARM64`, `ARM`) and release ring (`Retail`, `RP`, `WIS`, `WIF`), inspect dependencies and older versions, or add local `.appx` / `.msix` packages.

<p align="center">
  <img src="assets/screenshots/01-get-packages.png" alt="Get Packages View" width="820"/>
</p>

### Installed Apps — List & Grid (Card) Views
Scan installed Store apps (`All Users` or `Current User`), optionally include system & Windows Framework packages, compare installed versions against Store versions, batch-update or uninstall, and switch seamlessly between List and responsive 3×3 Grid (Card) views.

| List View | Grid (Card) View |
|---|---|
| <img src="assets/screenshots/02-installed-list.png" alt="Installed Apps List View" width="430"/> | <img src="assets/screenshots/03-installed-grid.png" alt="Installed Apps Grid View" width="430"/> |

### Winget Manager — Real-Time Telemetry & Views
Manage Winget packages across sources, filter updates, monitor live download progress (`%`, MB, MB/s, ETA) and stage transitions (`Downloading → Verifying → Installing → Done`), and toggle between List and Card layouts.

| List View | Grid (Card) View |
|---|---|
| <img src="assets/screenshots/04-winget-list.png" alt="Winget List View" width="430"/> | <img src="assets/screenshots/05-winget-grid.png" alt="Winget Grid View" width="430"/> |

### Settings, Themes & Self-Update
Customize language (`English` / `Türkçe`), choose from **15 themes**, adjust typography and background overlays, pick from 4 loading animation styles, set default views, and check or apply GitHub self-updates directly in-app.

<p align="center">
  <img src="assets/screenshots/06-settings.png" alt="Settings View" width="820"/>
</p>

---

## Key Features

- **Single-File Portable Hybrid Script:** Runs as a double-clickable `.cmd` with automatic UAC elevation and zero installation required.
- **Microsoft Store Package Fetcher:**
  - Built-in quick catalog with **293 apps**, plus support for Store URLs, Product IDs, and PackageFamilyNames.
  - Strict architecture filtering (`x64`, `x86`, `ARM64`, `ARM`, `neutral`) with no silent wrong-arch fallbacks.
  - Independent latest bundle + arch-specific package ranking with automatic dependency grouping.
- **Installed Store Apps Manager:**
  - Compares installed bundle/main versions against Microsoft Store versions in parallel with 403 rate-limit protection and automatic retry.
  - Supports single-click Store page launch, install-folder opening, CSV/JSON export, hiding apps, and persistent checkbox selections.
- **Winget Integration:**
  - Live download percentage, size, speed (MB/s), ETA, and stage tracking during upgrades, plus automatic list refresh after batch completion.
  - Context menu for individual upgrades, uninstalls, package info, command copying, and ignoring updates.
- **Downloads & History:**
  - Concurrent download queue with progress, `.part` cleanup, one-click `Clear` for all package artifacts, and searchable operation history.
- **Personalization & Self-Update:**
  - **15 Themes:** `Dark`, `Light`, `iTunes`, `Intel`, `Dracula`, `Nord`, `Solarized Dark`, `Solarized Light`, `Monokai`, `Synthwave`, `Cyberpunk`, `Gruvbox`, `Tokyo Night`, `Catppuccin`, `GitHub Dark`.
  - **4 Loading Animations:** `Spinner`, `Dots`, `Progress bar`, `None`.
  - Automatic startup update check against GitHub Releases with one-click download, verification, and restart.

---

## Quick Start

1. Download **`Microsoft_Store_App_Manager.cmd`** from the [**Latest Release (v2.3.3)**](https://github.com/gglemas/Microsoft_Store_App_Manager/releases/latest).
2. Double-click `Microsoft_Store_App_Manager.cmd` and approve the UAC administrator prompt.

> [!NOTE]
> Self-update works starting from **v2.3.3** onward. Older builds (`v2.3.2` and earlier) do not support automatic updating and should be replaced manually with `v2.3.3`.

### CLI / Console Mode

Run without launching the GUI using command-line flags:

```bat
Microsoft_Store_App_Manager.cmd -NoGUI
Microsoft_Store_App_Manager.cmd -List
Microsoft_Store_App_Manager.cmd -Fetch SpotifyAB.SpotifyMusic -Arch x64 -Ring Retail -Download
Microsoft_Store_App_Manager.cmd -Fetch 9NKSQGP7F2NH -Arch x64 -Download -Install
Microsoft_Store_App_Manager.cmd -Update
```

---

## Developers

| Developer | Role |
|---|---|
| **[gglemas](https://github.com/gglemas)** | Creator & Lead Developer — Architecture, core Store/Winget engine, WPF design, release management |
| **Antigravity (Google DeepMind) · Gemini 4** | AI Co-Developer — Feature engineering, UI/UX refinements, bug fixes, self-update & documentation |

---

<details>
<summary>🇹🇷 Türkçe Tanıtım</summary>

### Microsoft Store App Manager (v2.3.3)

**Microsoft Store App Manager**, Microsoft Store uygulamalarının `.appx` / `.msix` / `.appxbundle` / `.msixbundle` paketlerini ve bağımlılıklarını doğrudan indirme, bilgisayardaki kurulu Mağaza uygulamalarını sürüm karşılaştırmasıyla güncelleme/kaldırma ve Winget paketlerini gerçek zamanlı indirme telemetrisiyle yönetme imkânı sunan **tek dosyalık** taşınabilir bir WPF + CLI aracıdır.

- **Paket Getir:** 293 popüler uygulamalık dahili katalog, ürün adı / ID (`9N...`, `XP...`) / PFN veya Mağaza linkiyle arama, katı mimari filtresi (`x64`, `x86`, `ARM64`, `ARM`) ve bağımlılık gruplama.
- **Program Listesi & Winget:** Liste ve 3×3 Izgara (Kart) görünümü, kalıcı checkbox seçimleri, 4 farklı yükleme animasyonu, gerçek zamanlı indirme hızı/ETA/aşama takibi.
- **Kişiselleştirme & Otomatik Güncelleme:** Türkçe/İngilizce canlı dil desteği, 15 yerleşik tema, özelleştirilebilir yazı tipi ve açılışta GitHub üzerinden tek tıkla kendini güncelleme (`v2.3.3` ve sonrası).

#### Geliştiriciler
- **[gglemas](https://github.com/gglemas)** — Kurucu & Baş Geliştirici
- **Antigravity (Google DeepMind) · Gemini 4** — Yapay Zekâ Yardımcı Geliştirici

</details>
