# Ruhsat360 — iPhone, iPad ve Mac uygulaması

SwiftUI ile yazılmış tek hedefli (iOS + macOS) native uygulama. Web paneliyle
aynı Firebase projesini (Auth, Firestore, Functions) ve aynı güvenlik
kurallarını kullanır.

## Gereksinimler

- Xcode 26 veya üstü
- XcodeGen (`brew install xcodegen`)
- `Ruhsat360/Resources/GoogleService-Info.plist` (depoda; Firebase konsolundaki Apple uygulaması
  `com.ruhsat360.app`)

## Projeyi oluşturma ve çalıştırma

```bash
cd apple
xcodegen generate
open Ruhsat360.xcodeproj
```

Xcode'da hedef olarak bir iPhone/iPad simülatörü seçip **Run** (⌘R).
`.xcodeproj` git'e eklenmez; `project.yml` değiştikçe yeniden üretilir.

Komut satırından simülatör derlemesi:

```bash
xcodebuild -project Ruhsat360.xcodeproj -scheme Ruhsat360 \
  -destination 'generic/platform=iOS Simulator' build
```

İmzalama: Team ID `project.yml` içinde (`DEVELOPMENT_TEAM`), imzalama
otomatik. Mac'te çalıştırma ve gerçek cihaza yükleme için Xcode'da Apple
Hesabı ekli olmalı (Settings → Accounts).

Komut satırından Mac derlemesi:

```bash
xcodebuild -project Ruhsat360.xcodeproj -scheme Ruhsat360 \
  -destination 'platform=macOS' -allowProvisioningUpdates build
```

Push bildirimleri: Ruhsat360-iOS/macOS.entitlements içinde
`aps-environment`; APNs Auth Key Firebase konsoluna (Cloud Messaging →
Apple uygulaması) yüklenmiş olmalı.

## Yapı

| Klasör | İçerik |
|---|---|
| `App/` | Uygulama girişi, oturum durumuna göre ekran seçimi |
| `Core/` | `SessionStore` (giriş, ofis/üyelik yükleme), modeller, marka renkleri |
| `Features/Auth/` | Giriş ve ilk şifre değiştirme ekranları |
| `Features/Home/` | Ana ekran |
