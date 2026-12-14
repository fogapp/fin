FIN — logo kit (S1 Pure Fin)

NOTE: this kit is the earlier logo. The app now wears the brushed fin: its favicons, web app
icons and manifest are in frontend/public/, and the in-app mark is frontend/src/assets/
fin-mark-on-dark.svg / fin-mark-on-light.svg (see frontend/DESIGN.md, section 3). The colours
there are #8FC46B (mark on dark), #447C33 (mark on light) and the tile #0B140D / #16271A / #25402A.
What follows describes the earlier kit, kept for reference.

svg/       Masters. fin-mark.svg = the fin on a transparent background. Mono versions (green / white / black)
           for single-colour use. Lockups = fin + FIN wordmark (text converted to outlines, no font needed).
           fin-app-icon.svg = the fin on the dark green tile.
png/       Transparent PNGs: the fin at 256–2048 px, the lockups at 1800 px wide (horizontal) and 1000 px wide (stacked).
app-store-1024.png  Full-bleed square app icon; iOS rounds the corners itself.
fin-brand-preview.png  The whole kit on one sheet.

Favicons and web app icons live in frontend/public/ (favicon.ico, favicon.svg, favicon-light.svg,
favicon-16.png, favicon-32.png, apple-touch-icon.png, icon-*.png, site.webmanifest). They are the
brushed fin now, not this kit's drawing.

Colours: dark asparagus #3B5A34 · deep #1A3020 · leaf #5A8A4A · highlight #C9E6A6
Wordmark ink: #2B4327 (on light) / #CFE3B6 (on dark). Font: Cormorant Garamond SemiBold, letter-spacing 0.3em.

The <head> links are in frontend/index.html; site.webmanifest sets theme_color #16271A.
