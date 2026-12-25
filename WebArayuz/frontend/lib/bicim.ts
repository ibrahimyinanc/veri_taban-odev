const TARIH = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/;
const sayi = new Intl.NumberFormat("tr-TR", { maximumFractionDigits: 2 });

/** Anahtar adına bakarak hücre değerini Türkçe biçimler. */
export function bicimle(deger: unknown, anahtar = ""): string {
  if (deger === null || deger === undefined || deger === "") return "—";
  if (typeof deger === "boolean") return deger ? "Evet" : "Hayır";
  if (typeof deger === "number") {
    if (/(ID|Yil|^Ay|^Oturum|Numarasi|No|Satiri|ModelYili)$/.test(anahtar)) return String(deger);
    if (/(Tutar|Fiyat|Ciro|Ucret|Maliyet|Cezasi|Karsilanan|Yansiyan|Kalan)/i.test(anahtar)) return para(deger);
    if (/(MiKati|Mi|Acik)$/.test(anahtar) && (deger === 0 || deger === 1)) return deger === 1 ? "Evet" : "Hayır";
    return sayi.format(deger);
  }
  if (typeof deger === "string" && TARIH.test(deger)) {
    const t = new Date(deger);
    return deger.endsWith("T00:00:00")
      ? t.toLocaleDateString("tr-TR")
      : t.toLocaleString("tr-TR", { dateStyle: "short", timeStyle: "short" });
  }
  if (typeof deger === "object") return JSON.stringify(deger);
  return String(deger);
}

export function para(deger: unknown): string {
  if (typeof deger !== "number") return "—";
  return deger.toLocaleString("tr-TR", { style: "currency", currency: "TRY", maximumFractionDigits: 2 });
}

/** "PlanlananBitisTarihi" -> "Planlanan Bitis Tarihi" */
export function baslikYap(anahtar: string): string {
  return anahtar.replace(/([a-zçğıöşü0-9])([A-ZÇĞİÖŞÜ])/g, "$1 $2");
}

/** Date -> <input type="datetime-local"> değeri (yerel saat) */
export function yerelGirdi(d: Date): string {
  const p = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

export function gunEkle(gun: number, saat = 10): Date {
  const d = new Date();
  d.setDate(d.getDate() + gun);
  d.setHours(saat, 0, 0, 0);
  return d;
}

/** JSON metnini okunur hale getirir (geçersizse olduğu gibi döner). */
export function jsonGuzel(metin: unknown): string {
  if (typeof metin !== "string") return bicimle(metin);
  try {
    return JSON.stringify(JSON.parse(metin), null, 1).replace(/\n\s*/g, " ");
  } catch {
    return metin;
  }
}
