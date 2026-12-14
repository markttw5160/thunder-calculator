# Thunder Calculator

An exact-value calculator built for gaokao practice: 1÷3 shows 1/3, √8 shows 2√2. Fractions auto-reduce, roots stay in simplest form, π stays π; press equals again to switch between exact value and decimal. Portrait is a plain calculator, landscape opens the full scientific keypad, and rotating never loses your expression. Calculators are banned in the exam hall — this is for practice and checking answers.

## Device and platform

Built for the XTEINK X4 Pro E Ink reader (InkApp devices such as S4 and X4 Classic where supported), written in Lua on the InkApp AI Studio platform. Current version: 1.0.3 (see `project-files/manifest.json`).

## Structure

- `project-files/` — the app source (Lua). Entry point and modules live here; `manifest.json` describes the app.
- `assets/` — icons and artwork in raw and `.xic` runtime form.
- `xtapp-studio/` — Studio project metadata from the export, kept so the project can be re-imported into InkApp AI Studio.

## Status

Maintained by Mark. Exported from InkApp AI Studio for open-source release; the feedback QR asset was removed from this public copy.

## License

MIT
