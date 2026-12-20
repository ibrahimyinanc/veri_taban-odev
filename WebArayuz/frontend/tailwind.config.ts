import type { Config } from "tailwindcss";

/*
 * Açık / koyu tema:
 * Arayüzde kullanılan renk skalaları CSS değişkenlerine bağlanır (app/globals.css).
 * Koyu temada (<html class="dark">) her skala ters çevrilir: 50 <-> 950, 100 <-> 900 ...
 * Böylece bg-white / bg-slate-50 / text-slate-900 gibi sınıflar her iki temada da doğru görünür.
 * "zinc" skalası bilerek değiştirilmez: SQL kod kutusu her iki temada koyu kalır.
 */
const SKALALAR = ["slate", "teal", "emerald", "sky", "rose", "amber", "violet", "indigo"] as const;
const TONLAR = ["50", "100", "200", "300", "400", "500", "600", "700", "800", "900", "950"] as const;

const degiskenRenkler = Object.fromEntries(
  SKALALAR.map((s) => [s, Object.fromEntries(TONLAR.map((t) => [t, `rgb(var(--${s}-${t}) / <alpha-value>)`]))]),
);

const config: Config = {
  darkMode: "class",
  content: ["./app/**/*.{ts,tsx}", "./components/**/*.{ts,tsx}", "./lib/**/*.{ts,tsx}"],
  theme: {
    extend: {
      colors: {
        ...degiskenRenkler,
        white: "rgb(var(--white) / <alpha-value>)",
      },
      fontFamily: {
        sans: ['"Segoe UI Variable"', '"Segoe UI"', "system-ui", "-apple-system", "Roboto", '"Helvetica Neue"', "Arial", "sans-serif"],
        mono: ['"Cascadia Code"', "Consolas", '"SFMono-Regular"', "Menlo", "monospace"],
      },
      boxShadow: {
        kart: "0 1px 2px rgb(var(--slate-900) / 0.04), 0 1px 3px rgb(var(--slate-900) / 0.06)",
      },
    },
  },
  plugins: [],
};
export default config;
