# Adım 5 — Web Arayüzü (.NET 8 Web API + Next.js)

Veritabanındaki tüm SQL nesnelerini canlı tetikleyip sonuçlarını gösteren arayüz.
Her sayfanın altındaki **"Çalışan T-SQL"** kutusu, o işlemde SQL Server'a giden komutu,
parametreleri ve süreyi gösterir. Sunumda "şu an hangi nesne çalıştı?" sorusuna doğrudan cevap verir.

```
05_WebArayuz/
├── backend/AracKiralama.Api   .NET 8 Minimal API + Dapper (port 5080)
└── frontend                   Next.js 14 + TypeScript + Tailwind (port 3000)
```

## Gereksinimler

- 01–04 numaralı SQL scriptleri çalıştırılmış olmalı
- [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0)
- [Node.js 20 veya üzeri](https://nodejs.org/)

## Çalıştırma

**1. Backend** (bir terminalde):

```bash
cd backend/AracKiralama.Api
dotnet run
```

Swagger: http://localhost:5080/swagger · Bağlantı testi: http://localhost:5080/api/saglik

Bağlantı cümlesi `appsettings.json` dosyasında. Varsayılan değer Windows kimlik doğrulamasıyla
`localhost` üzerindeki varsayılan instance'a bağlanır. Adlandırılmış bir instance kullanıyorsanız
`Server=localhost` kısmını `Server=localhost\\SQLEXPRESS` gibi değiştirin.

**2. Frontend** (ikinci bir terminalde):

```bash
cd frontend
npm install
npm run dev
```

Arayüz: http://localhost:3000

Backend farklı bir adreste çalışıyorsa `frontend` klasöründe `.env.local` adlı bir dosya
oluşturup içine şu satırı yazın (varsayılan değer `http://localhost:5080`):

```
NEXT_PUBLIC_API_URL=http://localhost:5080
```

## Sayfalar ve SQL nesneleri

| Sayfa | Gösterilen SQL nesnesi |
|---|---|
| Panel | Indexed View `WITH (NOEXPAND)`, nesne sayıları, son denetim kayıtları |
| Araçlar | `filo.vMusaitAraclar` (view), `filo.fn_SubeMusaitAraclar` (iTVF), JSON indeksi |
| Dinamik Fiyat | `usp_DinamikFiyatHesapla` (OUTPUT parametreleri), `fn_DinamikFiyatCarpani` (inline scalar UDF) |
| Kiralama | `usp_AracKiralaVeOde` (XACT_ABORT, TRY/CATCH, XACT_STATE, RCSI/SNAPSHOT), eşzamanlılık demosu |
| Aktif Sözleşmeler | `vAktifSozlesmeler` üzerinden UPDATE ve `WITH CHECK OPTION` testi (Msg 550) |
| Hasar Kaydı | `trg_HasarKaydi_AgirHasar` (AFTER INSERT trigger) |
| Raporlar | `vSubeCiroOzeti` (Indexed View), `DATE_BUCKET`, `DATETRUNC` |
| Ay Sonu Kontrolü | Cursor ile set-based (`LAG()`) kıyaslaması |
| Agent Job'ları | Job listesi / başlatma, yedekleme (`COMPRESSION, CHECKSUM`), arşivleme |
| Denetim | `denetim.IslemLog`, `denetim.HataLog` |

## Önerilen sunum akışı (~10 dakika)

1. **Panel** — 30 tablo, ~40.000 satır, nesne sayıları. Ciro Indexed View'dan geliyor.
2. **Araçlar → Tarih aralığına göre** — iTVF ve içindeki inline UDF ile dinamik fiyat. Ardından
   **Donanım araması** sekmesi: JSON sorgusu.
3. **Dinamik Fiyat** — yaz/bayram tarihi ile kış tarihini karşılaştırın; sezon çarpanı değişir.
   OUTPUT parametreleri ve `is_inlineable = Evet`.
4. **Kiralama** — bir araç kiralayın; sonra **Eşzamanlılık demosu**: iki oturumdan yalnızca biri
   kazanır (Hata 50210). SNAPSHOT modunda Denetim → Hata kayıtlarında 3960 görünür.
5. **Aktif Sözleşmeler** — "Not ekle" başarılı, "CHECK OPTION testi" Msg 550 ile engellenir.
6. **Hasar Kaydı** — Müsait bir araca **Ağır** hasar girin: durum `Müsait → Bakımda`,
   trigger'ın JSON denetim kaydı ve onarım bakımı ekranda. Hafif hasarla farkı gösterin.
7. **Ay Sonu Kontrolü** — "İki yöntemi kıyasla": süreler, hız katı, sonuç farkı = 0.
8. **Agent Job'ları** — "Tam yedek al" ve yedek geçmişi; "Arşivlemeyi çalıştır".

## Notlar

- Kiralama, eşzamanlılık demosu, hasar kaydı, not ekleme, kalıcı ay sonu çalıştırma ve
  yedek/arşiv butonları **veriyi gerçekten değiştirir**. Sunumdan önce temiz veri isterseniz
  `04_Sentetik_Veri.sql` dosyasını yeniden çalıştırın.
- CHECK OPTION testi ve cursor/set-based kıyaslaması her zaman ROLLBACK eder; veri değişmez.
- İş kuralı hataları (`THROW 50xxx`) arayüzde hata numarasıyla birlikte gösterilir ve
  `denetim.HataLog` tablosuna da yazılır.
