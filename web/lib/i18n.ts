import ko from "@/messages/ko.json";
import en from "@/messages/en.json";
import ja from "@/messages/ja.json";

export const locales = ["ko", "en", "ja"] as const;
export type Locale = (typeof locales)[number];

export function isLocale(value: string | undefined | null): value is Locale {
  return value != null && (locales as readonly string[]).includes(value);
}

/// 기본 locale은 NEXT_PUBLIC_DEFAULT_LOCALE(.env.example에 문서화)를 따르고, 미설정/무효 시 ko.
const envDefault = process.env.NEXT_PUBLIC_DEFAULT_LOCALE;
export const defaultLocale: Locale = isLocale(envDefault) ? envDefault : "ko";

const dictionaries = { ko, en, ja } as const;
export type Dictionary = (typeof dictionaries)[Locale];

export function getDictionary(locale: string): Dictionary {
  return isLocale(locale) ? dictionaries[locale] : dictionaries[defaultLocale];
}
