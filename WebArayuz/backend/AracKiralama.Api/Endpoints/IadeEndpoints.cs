using System.Data;
using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class IadeEndpoints
{
    private const string ProsedurSql = """
        DECLARE @EkTahsilat DECIMAL(19,2), @IadeEdilenDepozito DECIMAL(19,2);

        EXEC kiralama.usp_AracIadeAl
             @SozlesmeID = @SozlesmeID, @PersonelID = @PersonelID,
             @IadeKm = @IadeKm, @IadeYakit = @IadeYakit,
             @IadeTarihi = @IadeTarihi, @IadeSubeID = @IadeSubeID,
             @OdemeYontemi = @OdemeYontemi, @KartSonDortHane = @KartSonDortHane,
             @EkTahsilat = @EkTahsilat OUTPUT, @IadeEdilenDepozito = @IadeEdilenDepozito OUTPUT;
        """;

    public static void MapIadeEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/iade").WithTags("Araç İade (Transaction)");

        // İade bekleyen sözleşmeler: km limiti, depozito ve açık hasar bilgisiyle
        g.MapGet("/bekleyen", (string? ara, Db db) => db.ListeAsync("""
            SELECT TOP (200)
                    k.SozlesmeID, k.SozlesmeNo,
                    m.MusteriID, m.Ad + N' ' + m.Soyad      AS Musteri,
                    a.AracID, a.Plaka, ma.MarkaAdi + N' ' + mo.ModelAdi AS Arac, kt.KategoriAdi,
                    k.IadeSubeID, s.SubeAdi                 AS IadeSubesi,
                    k.BaslangicTarihi, k.PlanlananBitisTarihi,
                    k.BaslangicKm, k.BaslangicYakit, k.GunlukUcret,
                    kt.GunlukKmLimiti, kt.KmAsimUcreti,
                    k.NetTutar, k.GecikmeCezasi, k.Durum,
                    CASE WHEN k.PlanlananBitisTarihi < SYSDATETIME() THEN 1 ELSE 0 END AS GecikmisMi,
                    oc.OdenmisCeza,
                    dep.BlokeDepozito,
                    hs.AcikHasarSayisi
            FROM    kiralama.KiralamaSozlesme AS k
            JOIN    kiralama.Musteri     AS m  ON m.MusteriID   = k.MusteriID
            JOIN    filo.Arac            AS a  ON a.AracID      = k.AracID
            JOIN    filo.Model           AS mo ON mo.ModelID    = a.ModelID
            JOIN    filo.Marka           AS ma ON ma.MarkaID    = mo.MarkaID
            JOIN    filo.AracKategori    AS kt ON kt.KategoriID = mo.KategoriID
            JOIN    filo.Sube            AS s  ON s.SubeID      = k.IadeSubeID
            OUTER APPLY (SELECT ISNULL(SUM(CASE WHEN d.HareketTipi = N'Bloke' THEN d.Tutar ELSE -d.Tutar END), 0) AS BlokeDepozito
                         FROM kiralama.DepozitoHareket AS d WHERE d.SozlesmeID = k.SozlesmeID) AS dep
            -- Bu sözleşme için daha önce ödenmiş gecikme cezası (trafik cezası ödemeleri hariç)
            OUTER APPLY (SELECT ISNULL(SUM(o.Tutar), 0) AS OdenmisCeza
                         FROM kiralama.Odeme AS o
                         WHERE o.SozlesmeID = k.SozlesmeID AND o.OdemeTipi = N'Ceza'
                           AND o.Durum IN (N'Başarılı', N'Beklemede')
                           AND NOT EXISTS (SELECT 1 FROM hasar.TrafikCezasi AS tc WHERE tc.OdemeID = o.OdemeID)) AS oc
            OUTER APPLY (SELECT COUNT(*) AS AcikHasarSayisi
                         FROM hasar.HasarKaydi AS h WHERE h.SozlesmeID = k.SozlesmeID AND h.Durum <> N'Kapandı') AS hs
            WHERE   k.Durum IN (N'Aktif', N'Gecikmede')
              AND   (@ara IS NULL OR a.Plaka LIKE N'%' + @ara + N'%' OR k.SozlesmeNo LIKE @ara + N'%'
                                  OR m.Ad LIKE @ara + N'%' OR m.Soyad LIKE @ara + N'%')
            ORDER BY k.PlanlananBitisTarihi
            OPTION (RECOMPILE);
            """, new { ara = string.IsNullOrWhiteSpace(ara) ? null : ara.Trim() }));

        // STORED PROCEDURE: iade + gecikme / km / yakıt hesabı + depozito + araç durumu (tek transaction)
        g.MapPost("/", async (IadeIstek r, Db db) =>
        {
            var sw = Stopwatch.StartNew();
            bool kartli = r.OdemeYontemi is "Kredi Kartı" or "Banka Kartı";

            var p = new DynamicParameters();
            p.Add("@SozlesmeID", r.SozlesmeId);
            p.Add("@PersonelID", r.PersonelId);
            p.Add("@IadeKm", r.IadeKm);
            p.Add("@IadeYakit", r.IadeYakit, DbType.Byte);
            p.Add("@IadeTarihi", r.IadeTarihi, DbType.DateTime2);
            p.Add("@IadeSubeID", r.IadeSubeId);
            p.Add("@OdemeYontemi", r.OdemeYontemi, DbType.String, size: 12);
            p.Add("@KartSonDortHane", kartli ? r.KartSonDortHane : null, DbType.AnsiStringFixedLength, size: 4);
            p.Add("@EkTahsilat", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);
            p.Add("@IadeEdilenDepozito", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);

            await using var baglanti = db.Yeni();
            var sonuc = Db.IlkSatir(await baglanti.QueryAsync(
                "kiralama.usp_AracIadeAl", p, commandType: CommandType.StoredProcedure, commandTimeout: 60));

            var ciktilar = new
            {
                EkTahsilat         = p.Get<decimal?>("@EkTahsilat"),
                IadeEdilenDepozito = p.Get<decimal?>("@IadeEdilenDepozito")
            };

            return new ApiSonuc(new { ciktilar, sonuc }, ProsedurSql, r, sw.ElapsedMilliseconds);
        });
    }
}
