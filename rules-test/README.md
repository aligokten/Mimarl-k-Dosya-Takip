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
