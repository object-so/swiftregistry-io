/** KRW, VAT included; matches the server Pro billing amount. */
export const PRO_MONTHLY_KRW = 9_900;
export const proPrice = (template: string) => template.replace("{amount}", PRO_MONTHLY_KRW.toLocaleString("en-US"));
