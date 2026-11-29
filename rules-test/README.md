# Firestore kural testleri

Canlı Firestore kurallarının tek kaynağı depo kökündeki `firestore.rules`
dosyasıdır. `webapp/firestore.rules` onun birebir kopyası olmalıdır
(test öncesi `cmp` ile kontrol edilir).

Testler Firestore Emulator'da çalışır; canlı veritabanına dokunmaz
(proje kimliği `demo-` ile başlar). Java gerekir (macOS: `brew install openjdk`).

```bash
cd rules-test
npm install
npm test
```

Kurallarda yapılan her değişiklikten sonra testlerin tamamı geçmeden
kuralları canlıya (Firebase Console → Firestore → Rules) yayınlamayın.
Yeni bir yetki kuralı eklerken hem izin verilen akışı hem de engellenmesi
gereken durumu `rules.test.mjs` içine test olarak ekleyin.

## Davet fonksiyonu testleri

`functions.test.mjs`, `acceptPasswordInvite` Cloud Function'ını Auth,
Firestore ve Functions emülatörlerinde uçtan uca test eder (doğru/yanlış
geçici şifre, deneme kilidi, kullanıcı limiti, pasif ofis, rol koruması).

```bash
cd rules-test
npm run test:functions
```

Bu komut önce `functions/` bağımlılıklarını kurar ve emülatör için sahte
sır değerleri içeren `functions/.secret.local` dosyasını oluşturur (git'e
eklenmez).
