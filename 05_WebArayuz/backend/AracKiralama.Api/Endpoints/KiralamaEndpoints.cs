using System.Data;
using System.Diagnostics;
using System.Text.Json;
using AracKiralama.Api.Altyapi;
using Dapper;
using Microsoft.Data.SqlClient;

namespace AracKiralama.Api.Endpoints;

public static class KiralamaEndpoints
{
    private const string ProsedurSql = """
        DECLARE @SozlesmeID INT, @SozlesmeNo VARCHAR(20), @OdenenTutar DECIMAL(19,2);

        EXEC kiralama.usp_AracKiralaVeOde
             @MusteriID = @MusteriID, @AracID = @AracID, @PersonelID = @PersonelID,
             @PlanlananBitisTarihi = @PlanlananBitisTarihi, @OdemeYontemi = @OdemeYontemi,
             @BaslangicTarihi = @BaslangicTarihi, @IadeSubeID = @IadeSubeID, @KuponKodu = @KuponKodu,
             @EkHizmetlerJson = @EkHizmetlerJson, @KartSonDortHane = @KartSonDortHane,
             @TaksitSayisi = @TaksitSayisi, @IslemReferansNo = @IslemReferansNo,
             @SnapshotIsolation = @SnapshotIsolation,      -- 1 = SNAPSHOT, 0 = READ COMMITTED (RCSI)
             @SozlesmeID = @SozlesmeID OUTPUT, @SozlesmeNo = @SozlesmeNo OUTPUT, @OdenenTutar = @OdenenTutar OUTPUT;
        """;

    /// <summary>usp_AracKiralaVeOde parametrelerini hazırlar.</summary>
    private static DynamicParameters Parametreler(KiralamaIstek r)
    {
        // OPENJSON '$.EkHizmetID' yolu büyük/küçük harfe duyarlıdır: PascalCase gönderilir
        string? ekHizmetJson = r.EkHizmetler is { Count: > 0 }
            ? JsonSerializer.Serialize(r.EkHizmetler.Select(e => new { EkHizmetID = e.EkHizmetId, Adet = e.Adet }))
            : null;

        bool kartli = r.OdemeYontemi is "Kredi Kartı" or "Banka Kartı";

        var p = new DynamicParameters();
        p.Add("@MusteriID", r.MusteriId);
        p.Add("@AracID", r.AracId);
        p.Add("@PersonelID", r.PersonelId);
        p.Add("@PlanlananBitisTarihi", r.PlanlananBitis, DbType.DateTime2);
        p.Add("@OdemeYontemi", r.OdemeYontemi, DbType.String, size: 12);
        p.Add("@BaslangicTarihi", r.Baslangic, DbType.DateTime2);
        p.Add("@IadeSubeID", r.IadeSubeId);
        p.Add("@KuponKodu", string.IsNullOrWhiteSpace(r.KuponKodu) ? null : r.KuponKodu.Trim().ToUpperInvariant(),
              DbType.AnsiString, size: 20);
        p.Add("@EkHizmetlerJson", ekHizmetJson, DbType.String, size: -1);
        p.Add("@KartSonDortHane", kartli ? r.KartSonDortHane : null, DbType.AnsiStringFixedLength, size: 4);
        p.Add("@TaksitSayisi", r.TaksitSayisi ?? (byte)1, DbType.Byte);
        p.Add("@IslemReferansNo", kartli ? "WEB-" + Guid.NewGuid().ToString("N")[..16].ToUpperInvariant() : null,
              DbType.AnsiString, size: 50);
        p.Add("@SnapshotIsolation", r.Snapshot);
        p.Add("@SozlesmeID", dbType: DbType.Int32, direction: ParameterDirection.Output);
        p.Add("@SozlesmeNo", dbType: DbType.AnsiString, direction: ParameterDirection.Output, size: 20);
        p.Add("@OdenenTutar", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);
        return p;
    }

    public static void MapKiralamaEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/kiralama").WithTags("Kiralama (Transaction)");

        // STORED PROCEDURE: SET XACT_ABORT ON + TRY/CATCH + XACT_STATE() + RCSI / SNAPSHOT
        g.MapPost("/", async (KiralamaIstek r, Db db) =>
        {
            var sw = Stopwatch.StartNew();
            var p = Parametreler(r);

            await using var baglanti = db.Yeni();
            var sonuc = Db.IlkSatir(await baglanti.QueryAsync(
                "kiralama.usp_AracKiralaVeOde", p, commandType: CommandType.StoredProcedure, commandTimeout: 60));

            var ciktilar = new
            {
                SozlesmeID  = p.Get<int?>("@SozlesmeID"),
                SozlesmeNo  = p.Get<string?>("@SozlesmeNo"),
                OdenenTutar = p.Get<decimal?>("@OdenenTutar")
            };

            return new ApiSonuc(new { ciktilar, sonuc }, ProsedurSql, r, sw.ElapsedMilliseconds);
        });

        /*
         * EŞZAMANLILIK DEMOSU
         * Aynı müsait araç için iki farklı müşteri, iki ayrı bağlantıdan AYNI ANDA kiralama yapar.
         * Prosedürdeki atomik "UPDATE ... WHERE Durum = N'Müsait'" sayesinde yalnızca biri başarılı olur;
         * diğeri 50210 hatası alır. SNAPSHOT modunda kaybeden oturum önce 3960 (update conflict) alır,
         * prosedür otomatik yeniden dener ve HataLog'a iki kayıt düşer.
         * NOT: Kazanan oturum gerçek bir kiralama oluşturur.
         */
        g.MapPost("/eszamanlilik-demo", async (EszamanlilikIstek r, Db db) =>
        {
            const string secimSql = """
                SELECT TOP (1) f.AracID, f.Plaka, f.MarkaAdi, f.ModelAdi, f.KategoriAdi, s.SubeID, s.SubeAdi
                FROM   filo.Sube AS s
                CROSS APPLY filo.fn_SubeMusaitAraclar(s.SubeID, @alis, @iade, NULL) AS f
                WHERE  s.AktifMi = 1
                  AND  f.MevcutDurum = N'Müsait'
                  AND  f.KategoriID IN (SELECT KategoriID FROM filo.AracKategori WHERE KategoriKodu IN ('EKO', 'KMP'))
                ORDER BY NEWID();
                """;
            const string musteriSql = """
                SELECT TOP (2) m.MusteriID
                FROM   kiralama.Musteri AS m
                CROSS JOIN (SELECT k.MinSurucuYasi, k.MinEhliyetYili
                            FROM filo.Arac AS a
                            JOIN filo.Model AS mo ON mo.ModelID = a.ModelID
                            JOIN filo.AracKategori AS k ON k.KategoriID = mo.KategoriID
                            WHERE a.AracID = @aracId) AS k
                WHERE  m.KaraListedeMi = 0
                  AND  m.MusteriTipi = N'Bireysel'
                  AND  DATEADD(YEAR, k.MinSurucuYasi, m.DogumTarihi) <= SYSDATETIME()
                  AND  DATEADD(YEAR, k.MinEhliyetYili, m.EhliyetAlisTarihi) <= SYSDATETIME()
                ORDER BY NEWID();
                """;

            var sw = Stopwatch.StartNew();
            var alis = DateTime.Now;
            var iade = alis.AddDays(2);

            await using var baglanti = db.Yeni();
            var arac = Db.IlkSatir(await baglanti.QueryAsync(secimSql, new { alis, iade }));
            if (arac is null)
                return Results.BadRequest(new { hata = "Demo için uygun müsait araç bulunamadı.", numara = 0 });

            var aracId = Convert.ToInt32(arac["AracID"]);
            var subeId = Convert.ToInt32(arac["SubeID"]);
            var musteriler = (await baglanti.QueryAsync<int>(musteriSql, new { aracId })).ToList();
            if (musteriler.Count < 2)
                return Results.BadRequest(new { hata = "Demo için iki uygun müşteri bulunamadı.", numara = 0 });

            var personelId = await baglanti.QueryFirstAsync<int>("""
                SELECT TOP (1) PersonelID FROM kiralama.Personel
                WHERE SubeID = @subeId AND AktifMi = 1 AND Unvan = N'Kiralama Danışmanı' ORDER BY PersonelID;
                """, new { subeId });

            var baslangicSinyali = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            async Task<object> Oturum(int sira, int musteriId)
            {
                await using var oturumBaglantisi = db.Yeni();
                await oturumBaglantisi.OpenAsync();          // bağlantı önceden açılır, ikisi aynı anda başlar
                await baslangicSinyali.Task;
                var oturumSure = Stopwatch.StartNew();

                var istek = new KiralamaIstek(musteriId, aracId, personelId, iade, "Nakit", null, null, null,
                                              null, null, 1, r.Snapshot);
                var p = Parametreler(istek);
                try
                {
                    var sonuc = Db.IlkSatir(await oturumBaglantisi.QueryAsync(
                        "kiralama.usp_AracKiralaVeOde", p, commandType: CommandType.StoredProcedure, commandTimeout: 60));
                    return new
                    {
                        Oturum = sira, MusteriID = musteriId, Basarili = true,
                        SozlesmeNo = p.Get<string?>("@SozlesmeNo"),
                        DenemeSayisi = sonuc is not null && sonuc.TryGetValue("DenemeSayisi", out var d) ? d : null,
                        HataNo = (int?)null,
                        Mesaj = "Kiralama başarılı",
                        SureMs = oturumSure.ElapsedMilliseconds
                    };
                }
                catch (SqlException ex)
                {
                    return new
                    {
                        Oturum = sira, MusteriID = musteriId, Basarili = false,
                        SozlesmeNo = (string?)null,
                        DenemeSayisi = (object?)null,
                        HataNo = (int?)ex.Number,
                        Mesaj = ex.Message,
                        SureMs = oturumSure.ElapsedMilliseconds
                    };
                }
            }

            var t1 = Oturum(1, musteriler[0]);
            var t2 = Oturum(2, musteriler[1]);
            baslangicSinyali.SetResult();
            var oturumlar = await Task.WhenAll(t1, t2);

            var hataLog = Db.Satirlar(await baglanti.QueryAsync("""
                SELECT TOP (5) HataID, HataZamani, HataNumarasi, HataMesaji, XactStateDegeri
                FROM   denetim.HataLog
                WHERE  ProsedurAdi = N'kiralama.usp_AracKiralaVeOde'
                  AND  HataZamani >= DATEADD(MINUTE, -1, SYSDATETIME())
                ORDER BY HataID DESC;
                """));

            var gosterilenSql = $"""
                -- Oturum 1 ve Oturum 2 aynı anda, ayrı bağlantılardan:
                {ProsedurSql}

                -- Prosedür içindeki kritik ifade (yarış durumunu engelleyen atomik güncelleme):
                UPDATE filo.Arac SET Durum = N'Kirada'
                WHERE  AracID = @AracID AND Durum = N'Müsait';   -- 0 satır => THROW 50210
                """;

            return Results.Ok(new ApiSonuc(
                new { arac, izolasyon = r.Snapshot ? "SNAPSHOT" : "READ COMMITTED (RCSI)", oturumlar, hataLog },
                gosterilenSql, new { aracId, musteriler, personelId, r.Snapshot }, sw.ElapsedMilliseconds));
        });
    }
}
