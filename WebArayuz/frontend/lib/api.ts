"use client";

import { useCallback, useEffect, useState } from "react";

export const API_ADRESI = process.env.NEXT_PUBLIC_API_URL ?? "http://localhost:5080";

export type Satir = Record<string, unknown>;

/** Backend'in her yanıtı: veri + çalıştırılan SQL + parametreler + süre */
export interface ApiSonuc<T = Satir[]> {
  veri: T;
  sql: string;
  parametreler?: unknown;
  sureMs: number;
}

export class ApiHata extends Error {
  numara?: number;
  constructor(mesaj: string, numara?: number) {
    super(mesaj);
    this.numara = numara;
  }
}

export async function api<T = Satir[]>(yol: string, init?: RequestInit): Promise<ApiSonuc<T>> {
  const yanit = await fetch(API_ADRESI + yol, {
    ...init,
    headers: { "Content-Type": "application/json", ...(init?.headers ?? {}) },
    cache: "no-store",
  });
  const govde = await yanit.json().catch(() => null);
  if (!yanit.ok) {
    throw new ApiHata(govde?.hata ?? `HTTP ${yanit.status}`, govde?.numara);
  }
  return govde as ApiSonuc<T>;
}

export const gonder = <T = Satir[]>(yol: string, govde?: unknown, method = "POST") =>
  api<T>(yol, { method, body: govde === undefined ? undefined : JSON.stringify(govde) });

export function hataMetni(e: unknown): string {
  if (e instanceof ApiHata) return e.numara ? `Hata ${e.numara}: ${e.message}` : e.message;
  if (e instanceof TypeError) return `API'ye ulaşılamadı. Backend (${API_ADRESI}) çalışıyor mu?`;
  return String(e);
}

/** Boş değerleri atlayarak sorgu dizesi üretir. */
export function sorguDizesi(degerler: Record<string, unknown>): string {
  const p = new URLSearchParams();
  for (const [k, v] of Object.entries(degerler)) {
    if (v !== null && v !== undefined && v !== "") p.set(k, String(v));
  }
  const s = p.toString();
  return s ? `?${s}` : "";
}

/** GET isteği yapan, yükleniyor / hata durumlarını tutan basit hook. yol null ise istek atılmaz. */
export function useVeri<T = Satir[]>(yol: string | null) {
  const [sonuc, setSonuc] = useState<ApiSonuc<T> | null>(null);
  const [hata, setHata] = useState<string | null>(null);
  const [yukleniyor, setYukleniyor] = useState(false);

  const yenile = useCallback(async () => {
    if (!yol) return;
    setYukleniyor(true);
    setHata(null);
    try {
      setSonuc(await api<T>(yol));
    } catch (e) {
      setHata(hataMetni(e));
    } finally {
      setYukleniyor(false);
    }
  }, [yol]);

  useEffect(() => {
    void yenile();
  }, [yenile]);

  return { sonuc, veri: sonuc?.veri, hata, yukleniyor, yenile };
}

/** POST / PUT gibi tek seferlik işlemler için hook. */
export function useIslem<T = Satir[]>() {
  const [sonuc, setSonuc] = useState<ApiSonuc<T> | null>(null);
  const [hata, setHata] = useState<string | null>(null);
  const [calisiyor, setCalisiyor] = useState(false);

  const calistir = useCallback(async (is: () => Promise<ApiSonuc<T>>) => {
    setCalisiyor(true);
    setHata(null);
    try {
      const s = await is();
      setSonuc(s);
      return s;
    } catch (e) {
      setHata(hataMetni(e));
      setSonuc(null);
      return null;
    } finally {
      setCalisiyor(false);
    }
  }, []);

  return { sonuc, veri: sonuc?.veri, hata, calisiyor, calistir, setSonuc };
}
