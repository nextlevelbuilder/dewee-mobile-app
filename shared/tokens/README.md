# Shared design tokens

Canonical mobile design tokens in W3C Design Tokens format (`dewee-tokens.json`), mathematically converted from `dewee-desktop-app/packages/ui/src/tokens.css` (OKLCH) into explicit sRGB values for both **Giấy (Light)** and **Đèn dầu (Dark)** themes.

## Rules for iOS and Android consumers

1. **No CSS filter hacks:** Dark-mode category/icon colors are defined explicitly (`categoryBlue`, `categoryGreen`, `bronze`, `accentPrimaryFill`, `successPrimaryFill`) rather than brightness filters.
2. **Minimum touch targets:** Every interactive control (buttons, chips, inline actions) must meet or exceed `44 pt` on iOS and `48 dp` on Android.
3. **Font bundles:** Bundle only `Be Vietnam Pro` (body), `Newsreader` (display/iOS large titles), and `JetBrains Mono` (IDs, trace refs, currency, code) — or verified system fallbacks. Do not bundle decorative script fonts (e.g., `Ms Madi`).
4. **Dynamic scaling:** Support Dynamic Type / Android Font Scale up to `200%` without clipping labels.
