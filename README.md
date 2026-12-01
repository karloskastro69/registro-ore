# Registro Ore BeFit

Sito per segnare le ore dei corsisti di BeFit Palestre Genova (sedi Fiumara e Brignole).
Ogni corsista entra con il suo codice personale; il responsabile gestisce corsisti, codici, palinsesto e riepiloghi.

- `index.html`: la pagina (generata, non modificarla a mano)
- `ro.js`: collegamento al database Supabase e schermata di accesso
- `config.js`: indirizzo e chiave pubblica del progetto Supabase
- `supabase/schema.sql`: tabelle e funzioni del database
- `tools/app.html` + `tools/build.py`: sorgente dell'app; `python3 tools/build.py` rigenera `index.html`

Il sito è pubblicato con GitHub Pages dal ramo `main`.
