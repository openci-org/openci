# Dashboard app icons

Use [GenuineCI Symbol Only v2](https://www.figma.com/design/KBsor1tH7h9KXdou3r8ZpR/GenuineCI?node-id=498-14380)
with the original 12% padding. `company_logo.png` is the opaque 1024px
full-bleed artwork. `company_logo_macos.png` is the matching 1024px macOS
tile with transparent margins and a shadow. Resize each output directly from
its master in linear light to preserve the fine rays at small sizes.

- **iOS and iPadOS** use the unmodified full-bleed PNG in the universal
  AppIcon slot. Xcode generates the device sizes.
- **macOS** uses the transparent tile at 16, 32, 64, 128, 256, 512 and 1024px.
- **Android** uses 48, 72, 96, 144 and 192px opaque launcher PNGs for older
  devices. For [adaptive icons](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive),
  center the 288px artwork on a transparent 432px canvas at xxxhdpi (72dp
  inside 108dp) over the black background. Android 13+ uses a separate
  monochrome alpha mask of the rays with the same bounds.
- **Web** uses the same 64px favicon as `apps/website/public/favicon.png`.
  The standalone Next.js site uses 48px. The Apple touch icon is 180px.
  The 192px and 512px PWA icons each have a maskable variant. Inset the
  artwork by 1/16 on each side and extend the dark edges so the arrowheads
  stay inside the [maskable safe zone](https://www.w3.org/TR/appmanifest/#icon-masks).
  Update the icon URLs in `web/index.html` and `web/manifest.json` when the
  artwork changes.

## Dashboard typefaces

- `NotoSansJP.ttf` and its SIL Open Font License link to the shared variable
  font and notice in `apps/website/src/assets/fonts`.
- `RobotoMono-Regular.ttf` (version 2.000985) is the unmodified font from
  Flutter 3.50.3's Dart DevTools assets. Copyright 2015 Google Inc.
  All Rights Reserved. Distributed under Apache License 2.0, included as
  `RobotoMono-LICENSE.txt`.
