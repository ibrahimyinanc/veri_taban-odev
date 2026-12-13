using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class HasarEndpoints
{
    private const string Sql = """
        DECLARE @OncekiDurum NVARCHAR(20) = (SELECT Durum FROM filo.Arac WHERE AracID = @AracID);
        DECLARE @SonLogID BIGINT = ISNULL((SELECT MAX(LogID) FROM denetim.IslemLog), 0);

        -- Bu INSERT, AFTER INSERT trigger'ını tetikler: hasar.trg_HasarKaydi_AgirHasar
        INSERT INTO hasar.HasarKaydi (HasarNo, AracID, SozlesmeID, MusteriID, HasarTarihi, HasarSeviyesi,
                                      HasarTuru, Aciklama, TahminiMaliyet)
        VALUES ('HS-WEB-' + LEFT(REPLACE(CONVERT(CHAR(36), NEWID()), '-', ''), 10),
                @AracID, @SozlesmeID,
                (SELECT MusteriID FROM kiralama.KiralamaSozlesme WHERE SozlesmeID = @SozlesmeID),
                DATEADD(MINUTE, -5, SYSDATETIME()), @Seviye, @Tur, @Aciklama, @TahminiMaliyet);

        DECLARE @HasarID INT = SCOPE_IDENTITY();

        -- Sonuç 1: araç durumu (önce / sonra)
        SELECT @HasarID AS HasarID, @OncekiDurum AS OncekiDurum, a.Durum AS YeniDurum, a.Plaka
        FROM   filo.Arac AS a WHERE a.AracID = @AracID;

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
                r.TahminiMaliyet
            });

            var arac = Db.IlkSatir(await sonuc.ReadAsync());
            var loglar = Db.Satirlar(await sonuc.ReadAsync());
            var bakim = Db.IlkSatir(await sonuc.ReadAsync());

            return new ApiSonuc(new { arac, loglar, bakim }, Sql, r, sw.ElapsedMilliseconds);
        });

        g.MapGet("/son", (Db db) => db.ListeAsync("""
            SELECT TOP (50) h.HasarID, h.HasarNo, a.Plaka, h.HasarTarihi, h.HasarSeviyesi, h.HasarTuru,
                            h.TahminiMaliyet, h.GerceklesenMaliyet, h.Durum, a.Durum AS AracDurumu
            FROM   hasar.HasarKaydi AS h
            JOIN   filo.Arac AS a ON a.AracID = h.AracID
            ORDER BY h.HasarID DESC;
            """));
    }
}
