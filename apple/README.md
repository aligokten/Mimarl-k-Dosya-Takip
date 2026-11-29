# Ruhsat360 — iPhone, iPad ve Mac uygulaması

SwiftUI ile yazılmış tek hedefli (iOS + macOS) native uygulama. Web paneliyle
aynı Firebase projesini (Auth, Firestore, Functions) ve aynı güvenlik
kurallarını kullanır.

## Gereksinimler

- Xcode 26 veya üstü
- XcodeGen (`brew install xcodegen`)
- `Ruhsat360/Resources/GoogleService-Info.plist`
  (Firebase konsolu → Proje ayarları → Apple uygulaması `com.ruhsat360.app`)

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

Mac sürümü, Apple Developer Program Team ID'si `project.yml` içindeki
`DEVELOPMENT_TEAM` alanına yazıldıktan sonra çalıştırılır (Firebase Auth,
macOS'ta Keychain paylaşımı için imzalı derleme ister).

## Yapı

| Klasör | İçerik |
|---|---|
| `App/` | Uygulama girişi, oturum durumuna göre ekran seçimi |
| `Core/` | `SessionStore` (giriş, ofis/üyelik yükleme), modeller, marka renkleri |
| `Features/Auth/` | Giriş ve ilk şifre değiştirme ekranları |
| `Features/Home/` | Ana ekran |
