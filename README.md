# BatteryPulse (iPhoneBattery)

Akku-, Prozess- & Tweak-Diagnose-Suite für **iPhone 14 Pro / iOS 16.5 mit Dopamine (Rootless Jailbreak)** – mit erweiterbarer SpringBoard-Tweak-Basis für zukünftige Stromspar-Profile (v2).

## Was macht BatteryPulse (v0.1.0)?

Ein einziges Rootless-`.deb`-Paket (`iphoneos-arm64`, Prefix `/var/jb`), das drei sauber getrennte Module kombiniert:

1. **SwiftUI App (`/var/jb/Applications/BatteryPulse.app`)**
   - **Akku-Dashboard (IOKit `AppleSmartBattery`)**:
     - Live Entlade-/Ladestrom in **mA** (korrekt vorzeichenbehaftet), **Watt**, **Spannung (V)**, **Temperatur (°C)** & **Thermal Pressure**
     - Echtzeit-Verlaufsgraph (Live-Sparkline)
     - **Akku-Tausch-Check**: Design-Kapazität vs. Nominale Kapazität vs. echte Roh-Max-Kapazität (`AppleRawMaxCapacity`), Ladezyklen, Innenwiderstand (`WeightedRa`), `Qmax`, Zellspannungen, BMS-Lebenszeitdaten & Netzteil-Details
     - Automatische Diagnose-Hinweise (z. B. hoher Entladestrom, verdächtige Roh-Kapazität, Crash-Looping Daemons, Wakeup-Fresser)
   - **Prozess- & Wakeup-Monitor (Root via `battmon`)**:
     - Misst über ein duales Snapshot-Fenster (`proc_pid_rusage` / `rusage_info_v4` + `mach_timebase_info`): **CPU %** (User/System/Background-QoS), **Idle- & Interrupt-Wakeups/s**, **A16-Energie-Accounting (mW)**, **Disk I/O** und **RAM (`phys_footprint`)**
     - **Crash-Loop-Detektor**: Durchsucht `CrashReporter` (letzte 24h) nach wiederholt abstürzenden Daemons & Jetsam-Spitzen
   - **Dopamine Tweak-Inspektor**:
     - Liest `/var/jb/Library/MobileSubstrate/DynamicLibraries` (`.dylib` + `.disabled` + Filter-`.plist`), klassifiziert die Injektions-Reichweite (`SpringBoard`, `Global UIKit`, `System-weit`, `Daemon`, `App`) und korreliert Tweaks direkt mit den aktuell aktiven/akkuhungrigen Prozessen
   - **Export & Steuerung**:
     - Text-Bericht kopieren oder vollständigen JSON-Dump über das iOS Share Sheet teilen
     - Steuerung des SpringBoard Live-HUD ohne Respring (Darwin Notifications + Shared Plist)

2. **Root-Helper & CLI (`/var/jb/usr/bin/battmon`, `setuid root`)**
   - Kann sowohl von der App als auch direkt per SSH / NewTerm genutzt werden:
     ```bash
     battmon --pretty                  # Einmalige Übersicht
     battmon --pretty --watch 2        # Live-Monitor im Terminal (alle 2s)
     battmon --battery --pretty        # Nur IOKit-Akkuwerte
     battmon --processes --sample-ms 1000 --pretty
     battmon --json                    # Vollständiger JSON-Dump
     ```

3. **Erweiterbare SpringBoard-Tweak-Basis (`BatteryPulseTweak.dylib`, `arm64 + arm64e`)**
   - Standardmäßig **0 Standby-Overhead** (Live-HUD ist standardmäßig aus; wenn aktiv, pausiert der Timer automatisch über `com.apple.springboard.lockstate` sobald das iPhone gesperrt wird)
   - Optionales, verschiebbares Live-HUD (`-215 mA · 0.8W · 31°C`) unterhalb der Dynamic Island
   - Vorbereitete IPC-Brücke (`BPTweakController.applyPowerProfileHooks`) für kommende **v2 Stromspar-Module** (z. B. ProMotion 60/80Hz Cap, Wakeup-/Daemon-Regeln, Overnight-Logger, Ladelimit)

---

## Installation (Dopamine Rootless)

### Über GitHub Actions (Empfohlen)
1. Öffne im Repository den Tab **Actions** → wähle den neuesten erfolgreichen Run von **Build Rootless DEB**.
2. Lade das Artifact **`BatteryPulse-rootless-deb`** herunter und entpacke die `.deb`-Datei auf dem iPhone (z. B. in Filza oder Dateien).
3. Öffne die `.deb`-Datei in **Sileo** oder **Zebra** → Installieren → Respring.
   - `postinst` setzt automatisch `chmod 4755 root:wheel` auf `/var/jb/usr/bin/battmon` und registriert `BatteryPulse.app` via `uicache`.

### Lokaler Build (macOS + Theos)
```bash
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```
Das fertige Paket liegt anschließend unter `packages/`.

---

## Projektstruktur

```text
├── Makefile                    # Theos Aggregate Makefile (rootless)
├── control                     # Debian-Paket-Metadaten (iphoneos-arm64)
├── layout/DEBIAN/              # postinst (setuid + uicache) & postrm
├── Shared/BPTelemetryTypes.h   # Gemeinsame Pfade, Keys & Darwin-Notifications
├── Helper/                     # `battmon` Root-Helper & CLI (IOKit, rusage_v4, Tweaks, Crashes)
├── Tweak/                      # `BatteryPulseTweak` (arm64 + arm64e SpringBoard-Basis & Live-HUD)
├── App/                        # `BatteryPulse.app` (SwiftUI UI + ObjC posix_spawn Bridge)
└── .github/workflows/build.yml # Automatischer CI-Build auf macos-15
```