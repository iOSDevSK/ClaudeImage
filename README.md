<p align="center">
  <img src="assets/icon-1024.png" width="128" alt="ClaudeImage icon">
</p>

# ClaudeImage — Cmd+V obrázka do terminálu (Claude Code)

Malá natívna macOS menu-bar appka (Swift, bez závislostí), ktorá rieši tento problém:

> CleanShot X (alebo čokoľvek iné) skopíruje obrázok do schránky. Vo Worde ho Cmd+V
> vloží, ale v iTerm2 / Terminali s Claude Code paste obrázka nefunguje — obrázok
> treba do okna pretiahnuť myšou, aby sa objavil ako `[Image #1]`.

## Ako to funguje (návrh)

Drag & drop súboru do terminálu v skutočnosti nerobí nič magické — terminál len
vloží **cestu k súboru ako text** a Claude Code ju rozpozná ako obrázok. Appka
teda robí presne to isté, len zo schránky:

```
CleanShot X → Copy (obrázok v schránke)
        │
   Cmd+V v iTerm2
        │
ClaudeImage (CGEvent tap zachytí Cmd+V)
        │
   Je v popredí terminál?  ──nie──▶ Cmd+V prejde normálne ďalej
        │ áno
   Je v schránke obrázok (a nie text)?  ──nie──▶ Cmd+V prejde normálne ďalej
        │ áno
   1. uloží PNG do ~/Pictures/ClaudeImage/img-YYYYMMDD-HHMMSS.png
   2. dočasne vymení schránku za cestu k súboru
   3. pošle syntetické Cmd+V (terminál vloží cestu textom)
   4. po 0,6 s vráti pôvodný obrázok späť do schránky
        │
Claude Code zobrazí [Image #1] — rovnako ako pri drag & drope
```

Ikonka v menu bare (medzi batériou a WiFi):

![ClaudeImage v menu bare](assets/menubar.png)

Kľúčové vlastnosti návrhu:

- **Zasahuje len v termináloch** (iTerm2, Terminal, Warp, kitty, Alacritty,
  WezTerm, Ghostty). Vo Worde, Slacku atď. sa správanie Cmd+V nemení.
- **Zasahuje len keď je v schránke čistý obrázok** (žiaden text). Keď kopíruješ
  text, Cmd+V funguje ako doteraz.
- **Skopírovaný súbor obrázka** (Cmd+C na .png vo Finderi, alebo CleanShot
  „Copy file") sa vloží priamo ako jeho cesta — nič sa neukladá nanovo.
- Schránka sa po vložení **obnoví do pôvodného stavu**, takže obrázok môžeš
  hneď potom pastnúť aj do Wordu.
- Súbory staršie ako 7 dní sa pri štarte appky automaticky mažú.
- Syntetický Cmd+V je označený magic hodnotou v event source, takže ho vlastný
  tap nezachytí druhýkrát (žiadna slučka).

## Inštalácia

**A) Hotová appka (Release):** stiahni `ClaudeImage-x.y.z.zip` z
[Releases](https://github.com/iOSDevSK/ClaudeImage/releases), rozbaľ a presuň
`ClaudeImage.app` do `/Applications`. Appka je podpísaná len ad-hoc, takže pri
prvom otvorení macOS zahlási neznámeho vývojára — otvor ju cez
pravý klik → **Open**, alebo zruš karanténu:

```bash
xattr -d com.apple.quarantine /Applications/ClaudeImage.app
```

**B) Build zo zdrojákov** (potrebuješ Xcode Command Line Tools):

```bash
./build.sh
open build/ClaudeImage.app
```

## Prvé spustenie — povolenia

Appka potrebuje **Accessibility** (kvôli odchytávaniu a posielaniu klávesov):

1. Po prvom spustení vyskočí systémový dialóg → **System Settings → Privacy &
   Security → Accessibility** → povoľ **ClaudeImage**.
2. Appka si to sama zistí a do pár sekúnd začne fungovať (netreba reštart).

Po **rebuilde** (nový `./build.sh`) môže macOS vyžadovať povolenie znova —
v Accessibility appku vypni/zapni, prípadne odstráň (−) a pridaj znova.

**Spúšťanie po štarte systému:** System Settings → General → Login Items →
pridaj `build/ClaudeImage.app`.

## Použitie

1. CleanShot X → screenshot → **Copy**.
2. Klikni do iTerm2 s bežiacim Claude Code.
3. **Cmd+V** → do promptu sa vloží cesta a Claude Code ukáže `[Image #1]`.

V menu bare (ikona fotky) sa dá appka dočasne vypnúť, otvoriť priečinok
s obrázkami alebo ukončiť.

## Riešenie problémov

- **Ikonka nie je v menu bare (macOS 26 + viac monitorov):** systém môže položku
  umiestniť mimo obrazovku (window frame s x < 0), keď nemá uloženú preferovanú
  pozíciu. Appka si ju preto pri štarte sama nastaví (`NSStatusItem Preferred
  Position Item-0`). Ak by ikonka opäť zmizla, pomôže:
  `defaults write sk.dvoran.claudeimage "NSStatusItem Preferred Position Item-0" -float 200`
  a reštart appky.
- **Diagnostika:** appka loguje do `/tmp/ClaudeImage.log` (stav ikonky, pozícia
  okna, obrazovky, event tap).
- **Cmd+V nič nerobí:** skontroluj Accessibility povolenie — po každom rebuilde
  ho macOS zruší (ad-hoc podpis) a treba ho v System Settings vypnúť/zapnúť.

## Obmedzenia / poznámky

- Keď je v popredí terminál, ale nebeží v ňom Claude Code (napr. vim), Cmd+V
  s obrázkom v schránke vloží cestu k súboru ako text. To je zámer — appka
  nevie, čo v termináli beží. Dá sa dočasne vypnúť cez menu bar.
- VS Code (integrovaný terminál) nie je v zozname zámerne — appka nevie
  rozlíšiť, či je fokus v editore alebo v termináli. Bundle ID sa dá doplniť
  v `Sources/main.swift` (`terminalBundleIDs`).
- Nezávisle od tejto appky: novšie verzie Claude Code vedia obrázok zo schránky
  vložiť aj natívne cez **Ctrl+V** (nie Cmd+V). Ak ti to nejde, skús updatnúť
  Claude Code — táto appka ale rieši aj muscle-memory Cmd+V.

## Licencia

[MIT](LICENSE)
