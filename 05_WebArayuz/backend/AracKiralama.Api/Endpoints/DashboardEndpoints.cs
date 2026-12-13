using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class DashboardEndpoints
{
    private const string Sql = """
        -- 1) Araç durum dağılımı
        SELECT Durum, COUNT(*) AS Adet FROM filo.Arac GROUP BY Durum ORDER BY Adet DESC;

        -- 2) Özet göstergeler (bu ayın cirosu Indexed View'dan NOEXPAND ile okunur)
        SELECT
            (SELECT COUNT(*) FROM kiralama.KiralamaSozlesme WHERE Durum IN (N'Aktif', N'Gecikmede'))        AS AktifSozlesme,
            (SELECT COUNT(*) FROM kiralama.KiralamaSozlesme
              WHERE Durum IN (N'Aktif', N'Gecikmede') AND PlanlananBitisTarihi < SYSDATETIME())              AS GecikmisIade,
            (SELECT COUNT(*) FROM kiralama.Rezervasyon
              WHERE Durum IN (N'Beklemede', N'Onaylandı') AND AlisTarihi >= SYSDATETIME())                    AS GelecekRezervasyon,
            (SELECT COUNT(*) FROM hasar.HasarKaydi WHERE Durum <> N'Kapandı')                                AS AcikHasar,
            (SELECT ISNULL(SUM(ToplamCiro), 0) FROM kiralama.vSubeCiroOzeti WITH (NOEXPAND)
              WHERE Yil = YEAR(SYSDATETIME()) AND Ay = MONTH(SYSDATETIME()))                                 AS BuAyCiro,
            (SELECT COUNT(*) FROM kiralama.Musteri)                                                          AS MusteriSayisi,
            (SELECT COUNT(*) FROM filo.Arac)                                                                 AS AracSayisi;

        -- 3) Son denetim kayıtları
        SELECT TOP (8) IslemZamani, SemaAdi + N'.' + TabloAdi AS Tablo, IslemTipi, KayitID, Aciklama, KaynakNesne
        FROM   denetim.IslemLog
        ORDER BY LogID DESC;

        -- 4) Veritabanındaki programlanabilir nesneler
        SELECT  CASE o.type WHEN 'U'  THEN N'Tablo'           WHEN 'V'  THEN N'View'
                            WHEN 'P'  THEN N'Stored Procedure' WHEN 'FN' THEN N'Scalar Fonksiyon'
                            WHEN 'IF' THEN N'Inline TVF'       WHEN 'TR' THEN N'Trigger' END AS NesneTuru,
                COUNT(*) AS Adet
        FROM    sys.objects AS o
        WHERE   o.is_ms_shipped = 0
          AND   o.type IN ('U', 'V', 'P', 'FN', 'IF', 'TR')
          AND   SCHEMA_NAME(o.schema_id) IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
        GROUP BY o.type
        UNION ALL
        SELECT N'İndeks', COUNT(*)
        FROM   sys.indexes AS i
        JOIN   sys.objects AS o ON o.object_id = i.object_id
        WHERE  o.is_ms_shipped = 0 AND i.index_id > 0
          AND  SCHEMA_NAME(o.schema_id) IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
        UNION ALL
        SELECT N'Toplam Satır', SUM(p.rows)
        FROM   sys.partitions AS p
        JOIN   sys.tables AS t ON t.object_id = p.object_id
        WHERE  p.index_id IN (0, 1)
          AND  SCHEMA_NAME(t.schema_id) IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim');
        """;

    public static void MapDashboardEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapGet("/api/dashboard", async (Db db) =>
        {
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            using var sonuc = await baglanti.QueryMultipleAsync(Sql);

            var aracDurum   = Db.Satirlar(await sonuc.ReadAsync());
            var ozet        = Db.IlkSatir(await sonuc.ReadAsync());
            var sonIslemler = Db.Satirlar(await sonuc.ReadAsync());
            var nesneler    = Db.Satirlar(await sonuc.ReadAsync());

            return new ApiSonuc(new { aracDurum, ozet, sonIslemler, nesneler }, Sql, null, sw.ElapsedMilliseconds);
        }).WithTags("Dashboard");
    }
}
