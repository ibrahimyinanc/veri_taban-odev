"use client";

import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from "react";

export type Tema = "acik" | "koyu";

const TemaBaglami = createContext<{ tema: Tema; degistir: () => void }>({ tema: "acik", degistir: () => {} });

const ANAHTAR = "arac-kiralama-tema";

/**
 * Sayfa çizilmeden ÖNCE çalışan küçük betik: kayıtlı tema (yoksa işletim sistemi tercihi)
 * <html> etiketine uygulanır, böylece koyu temada beyaz yanıp sönme olmaz.
 */
export const TEMA_BETIGI = `(function(){try{var t=localStorage.getItem('${ANAHTAR}');if(!t){t=window.matchMedia('(prefers-color-scheme: dark)').matches?'koyu':'acik'}if(t==='koyu'){document.documentElement.classList.add('dark')}}catch(e){}})();`;

export function TemaSaglayici({ children }: { children: ReactNode }) {
  const [tema, setTema] = useState<Tema>("acik");

  useEffect(() => {
    setTema(document.documentElement.classList.contains("dark") ? "koyu" : "acik");
  }, []);

  const degistir = useCallback(() => {
    const kok = document.documentElement;
    const yeni: Tema = kok.classList.contains("dark") ? "acik" : "koyu";
    kok.classList.add("tema-gecis");
    kok.classList.toggle("dark", yeni === "koyu");
    window.setTimeout(() => kok.classList.remove("tema-gecis"), 250);
    try {
      localStorage.setItem(ANAHTAR, yeni);
    } catch {
      /* gizli pencere vb. — tercih yalnızca bu oturumda geçerli olur */
    }
    setTema(yeni);
  }, []);

  return <TemaBaglami.Provider value={{ tema, degistir }}>{children}</TemaBaglami.Provider>;
}

export const useTema = () => useContext(TemaBaglami);
