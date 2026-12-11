# Fonts

`NotoSansJP-Regular-subset.otf` is Noto Sans JP Regular, cut down to Latin,
kana, Japanese punctuation and the kanji of JIS X 0208 (levels 1 and 2), so
the app can show Japanese names (the stops of the route) on systems without
a Japanese font. Licensed under the SIL Open Font License 1.1, see `OFL.txt`.

Made with HarfBuzz:

```bash
hb-subset NotoSansJP-Regular.otf --unicodes-file=jp-unicodes.txt -o NotoSansJP-Regular-subset.otf
```

where `jp-unicodes.txt` lists ASCII, Latin-1, general punctuation, arrows,
CJK symbols and punctuation, hiragana, katakana, full-width forms, and every
character of Shift_JIS (JIS X 0208).
