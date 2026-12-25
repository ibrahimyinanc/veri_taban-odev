namespace AracKiralama.Api.Altyapi;

public sealed record FiyatIstek(
    int SubeId,
    int KategoriId,
    DateTime Alis,
    DateTime Iade,
    int? MusteriId,
    int? AracId,
    string? KuponKodu);

public sealed record EkHizmetSecim(int EkHizmetId, int Adet);

public sealed record KiralamaIstek(
    int MusteriId,
    int AracId,
    int PersonelId,
    DateTime PlanlananBitis,
    string OdemeYontemi,
    DateTime? Baslangic,
    int? IadeSubeId,
    string? KuponKodu,
    List<EkHizmetSecim>? EkHizmetler,
    string? KartSonDortHane,
    byte? TaksitSayisi,
    bool Snapshot);

public sealed record EszamanlilikIstek(bool Snapshot);

public sealed record NotIstek(string? Not);

public sealed record HasarIstek(
    int AracId,
    int? SozlesmeId,
    string Seviye,
    string Tur,
    string? Aciklama,
    decimal TahminiMaliyet,
    decimal MusteriKusurOrani = 0,
    bool SigortaKarsiladiMi = false);

public sealed record JobIstek(string JobAdi);

public sealed record YedekIstek(string Tur);

public sealed record IadeIstek(
    int SozlesmeId,
    int PersonelId,
    int IadeKm,
    byte IadeYakit,
    DateTime? IadeTarihi,
    int? IadeSubeId,
    string OdemeYontemi,
    string? KartSonDortHane);
