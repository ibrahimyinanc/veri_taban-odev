using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class HasarEndpoints
{
    private const string Sql = """
        DECLARE @OncekiDurum NVARCHAR(20) = (SELECT Durum FROM filo.Arac WHERE AracID = @AracID);
        DECLARE @SonLogID BIGINT = ISNULL((SELECT MAX(LogID) FROM denetim.IslemLog), 0);

        -- Sözleşme verilmediyse aracın açık (Aktif / Gecikmede) sözleşmesine bağlanır
        DECLARE @SozID INT = @SozlesmeID;
        IF @SozID IS NULL
            SELECT TOP (1) @SozID = k.SozlesmeID
            FROM   kiralama.KiralamaSozlesme AS k
            WHERE  k.AracID = @AracID AND k.Durum IN (N'Aktif', N'Gecikmede')
            ORDER BY k.BaslangicTarihi DESC;
        ELSE IF NOT EXISTS (SELECT 1 FROM kiralama.KiralamaSozlesme WHERE SozlesmeID = @SozID AND AracID = @AracID)
            THROW 50750, N'Seçilen sözleşme bu araca ait değil.', 1;

        IF @KusurOrani NOT BETWEEN 0 AND 100
            THROW 50751, N'Müşteri kusur oranı 0 ile 100 arasında olmalıdır.', 1;

        -- Sözleşme yoksa sorumlu müşteri de yoktur: kusur oranı 0 kabul edilir
        IF @SozID IS NULL SET @KusurOrani = 0;

        -- Bu INSERT, AFTER INSERT trigger'ını tetikler: hasar.trg_HasarKaydi_AgirHasar
        INSERT INTO hasar.HasarKaydi (HasarNo, AracID, SozlesmeID, MusteriID, HasarTarihi, HasarSeviyesi,
                                      HasarTuru, Aciklama, TahminiMaliyet, SigortaKarsiladiMi, MusteriKusurOrani)
        VALUES ('HS-WEB-' + LEFT(REPLACE(CONVERT(CHAR(36), NEWID()), '-', ''), 10),
                @AracID, @SozID,
                (SELECT MusteriID FROM kiralama.KiralamaSozlesme WHERE SozlesmeID = @SozID),
                DATEADD(MINUTE, -5, SYSDATETIME()), @Seviye, @Tur, @Aciklama, @TahminiMaliyet,
                @Sigorta, @KusurOrani);

        DECLARE @HasarID INT = SCOPE_IDENTITY();

        -- Sonuç 1: araç durumu (önce / sonra) + bağlanan sözleşme ve müşteri payı
        SELECT @HasarID AS HasarID, @OncekiDurum AS OncekiDurum, a.Durum AS YeniDurum, a.Plaka,
               k.SozlesmeNo, h.MusteriKusurOrani, h.SigortaKarsiladiMi,
               CAST(h.TahminiMaliyet * h.MusteriKusurOrani / 100.0
                    * CASE WHEN h.SigortaKarsiladiMi = 1 THEN 0.20 ELSE 1.0 END AS DECIMAL(19,2)) AS TahminiMusteriPayi
        FROM   filo.Arac AS a
        JOIN   hasar.HasarKaydi AS h ON h.HasarID = @HasarID
        LEFT JOIN kiralama.KiralamaSozlesme AS k ON k.SozlesmeID = h.SozlesmeID
        WHERE  a.AracID = @AracID;

        -- Sonuç 2: trigger'ın yazdığı denetim kayıtları
        SELECT LogID, IslemZamani, SemaAdi + N'.' + TabloAdi AS Tablo, IslemTipi, KayitID, EskiDeger, YeniDeger,
               Aciklama, KaynakNesne
        FROM   denetim.IslemLog WHERE LogID > @SonLogID ORDER BY LogID;

        -- Sonuç 3: trigger'ın planladığı onarım bakımı
        SELECT TOP (1) BakimID, BakimTuru, BaslangicTarihi, Durum, Aciklama
        FROM   filo.AracBakim WHERE AracID = @AracID ORDER BY BakimID DESC;
        """;

    public static void MapHasarEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/hasar").WithTags("Hasar (Trigger)");

        g.MapPost("/", async (HasarIstek r, Db db) =>
        {
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            using var sonuc = await baglanti.QueryMultipleAsync(Sql, new
            {
                AracID = r.AracId,
                SozlesmeID = r.SozlesmeId,
                r.Seviye,
                r.Tur,
                Aciklama = string.IsNullOrWhiteSpace(r.Aciklama) ? null : r.Aciklama,
                r.TahminiMaliyet,
                KusurOrani = r.MusteriKusurOrani,
                Sigorta = r.SigortaKarsiladiMi
            });

            var arac = Db.IlkSatir(await sonuc.ReadAsync());
            var loglar = Db.Satirlar(await sonuc.ReadAsync());
            var bakim = Db.IlkSatir(await sonuc.ReadAsync());

            return new ApiSonuc(new { arac, loglar, bakim }, Sql, r, sw.ElapsedMilliseconds);
        });

        g.MapGet("/son", (Db db) => db.ListeAsync("""
            SELECT TOP (50) h.HasarID, h.HasarNo, a.Plaka, h.HasarTarihi, h.HasarSeviyesi, h.HasarTuru,
                            h.TahminiMaliyet, h.GerceklesenMaliyet, h.MusteriKusurOrani, h.SigortaKarsiladiMi,
                            h.Durum, a.Durum AS AracDurumu
            FROM   hasar.HasarKaydi AS h
            JOIN   filo.Arac AS a ON a.AracID = h.AracID
            ORDER BY h.HasarID DESC;
            """));
    }
}
