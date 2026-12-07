# Hermetic landing page: design record

Source: `docs/` (GitHub Pages). Plain static HTML, no build step. Combined pass of Hallmark (redesign, full), Impeccable (critique and polish floor) and Awwwards (concept and QA bar), 2026-12-07.

## Concept card

- **Idea:** the page is the grid. Hermetic's own 8 x 2 grid is the hero, and you drive it with the real keys.
- **Metaphor:** a design school's ruled timetable (Werkstatt): facts boxed in ink-ruled cells, categories coded by flat primaries.
- **Signature:** the live grid. Press 1, 2, ←, →, Space or N (or click the keycaps) and the blocks snap into cells exactly as Hermetic moves windows.
- **Emotion:** "oh, that's satisfying", within three seconds.
- **Motion verb:** snap into the cell (FLIP on transform, exponential ease-out, 420 ms for big blocks, 220 ms for small).
- **Screenshot:** the putty page, the black rules, red chat, blue browser and six yellow terminals locked into the grid under one headline.

Concepts weighed: (1) the page is the grid, picked: it could belong to no other product; (2) a keycap typewriter headline: fun but generic; (3) an ultrawide monitor scene: the old page's hand-drawn windows, which the floors ban.

## System

- **Theme:** Hallmark Werkstatt, putty colourway (`docs/tokens.css`, `docs/base.css`).
- **Colour codes:** red = chat, blue = browser, yellow = terminal. A primary only ever means its app. Ink fills mark the current choice.
- **Type:** Jost 700 capitals (display, keycaps), Karla 400/600 (body, labels, controls). Self-hosted in `docs/fonts/`.
- **Shape:** square everywhere, 3px ink rules box cells, 2px bars, 1px hairlines.
- **Motion:** only the grid moves. It idles through a short loop of scenes while nobody touches it, stops for 8 s after any input, pauses off screen, and goes instant under reduced motion. Buttons flood from the bottom on hover (transform only).
- **Deliberate departures:** Werkstatt is a static theme; the brief asked for animated and fun, so the grid moves. Product GIFs stay in colour: they are the real product, not photographs.

## Sections

1. Nav: wordmark, three anchors, GitHub.
2. Hero: headline and one sentence, then the live grid with its keycaps.
3. Shortcuts: the real product GIF, switched by a 2 x 5 ruled key grid.
4. Tour (ink band): the narrated walkthrough video.
5. Install: the three commands in a ruled sheet, the requirements as boxed cells.
6. Make it yours (blue field): the pitch for forking, GitHub and Product Hunt.
7. Footer: wordmark mast, links in columns.
