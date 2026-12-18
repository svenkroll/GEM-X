# GEM-X auf vast.ai: Körper- und Hand-Mocap aus Video

Stand: 17.12.2026. **Alles hier ist vorbereitet, aber noch nie ausgeführt.** Der erste Lauf ist der Test.

Ablauf: GitHub baut das Image und legt es öffentlich in die GHCR. Auf dem Mac mietet ein Skript eine GPU bei vast.ai, kopiert das Video per SSH hin, rechnet, holt die Ergebnisse und zerstört die Instanz wieder. Das Video liegt nur auf der gemieteten Maschine und ist danach weg.

## Dateien

| Datei | Läuft | Zweck |
|---|---|---|
| `vast/docker-ghcr.yml` | GitHub | Workflow, muss einmal nach `.github/workflows/` kopiert werden (siehe unten). Baut `vast/Dockerfile`, schiebt nach `ghcr.io/svenkroll/gem-x` |
| `vast/Dockerfile` | GitHub | Python 3.12, PyTorch 2.10.0 (CUDA 12.8), GEM-X mit `video,hand,render`. Ohne Gewichte |
| `vast/remote/fetch_weights.sh` | Instanz | lädt Gewichte und SOMA-Assets von Hugging Face |
| `vast/remote/run_clip.sh` | Instanz | Ausschnitt auf 30 fps, Körper, Hände, Export, Kontrollvideos |
| `vast/remote/export_npz.py` | Instanz | `.pt` nach `.npz` (für Blender) plus Liste der Felder |
| `vast/local/mocap.sh` | Mac | alles in einem, zerstört die Instanz am Ende immer |
| `vast/local/vast_up.sh`, `vast_run.sh`, `vast_down.sh` | Mac | die drei Schritte einzeln |
| `vast/local/config.env.example` | Mac | Vorlage für die Einstellungen |

Die Dateien des Originals (Dockerfile, .dockerignore, .gitignore) sind unverändert.

## Einmalig einrichten

1. **Image bauen.** Auf GitHub im Fork den Actions-Tab öffnen und Workflows erlauben (bei Forks standardmäßig aus). Dann committen und pushen:
   ```bash
   cd ~/code_local/GEM-X
   cp vast/docker-ghcr.yml .github/workflows/docker-ghcr.yml
   git add .github/workflows/docker-ghcr.yml vast
   git commit -m "vast.ai runtime image and scripts"
   git push
   ```
   Der Push startet den Workflow. Dauer geschätzt 10 bis 20 Minuten.
2. **Image öffentlich machen.** GitHub, Profil, Packages, `gem-x`, Package settings, Change visibility, Public. Ob das Paket schon öffentlich angelegt wird, weiß ich nicht sicher, deshalb einmal nachsehen.
3. **vast.ai.** `pip install vastai`, dann `vastai set api-key <KEY>`. Den öffentlichen SSH-Schlüssel im Konto hinterlegen (Account, SSH Keys). Guthaben aufladen.
4. **Hugging Face.** Token mit Leserecht erzeugen. Im Browser Zugang anfragen für `nvidia/EgoHand-v1` und `nvidia/RT-DETR-Hand-Detector-v1` (Hände). Ohne Zugang läuft nur der Körper.
5. **Konfiguration.**
   ```bash
   cd ~/code_local/GEM-X/vast/local
   cp config.env.example config.env
   ```
   `SSH_KEY` prüfen. Den Token nicht in den Chat posten, sondern im Terminal setzen: `export HF_TOKEN=hf_...`

## Benutzen

```bash
cd ~/code_local/GEM-X/vast/local
export HF_TOKEN=hf_...
./mocap.sh ~/code_local/bodypose/clip.mp4 5 60
```

Das nimmt ab Sekunde 5 für 60 Sekunden. Ergebnisse landen in `vast/runs/<video>_<datum>/`:

| Datei | Inhalt |
|---|---|
| `clip_30fps.mp4` | der ausgewertete Ausschnitt. **Gemeinsame Zeitachse für alles** |
| `motion.npz`, `motion.pt` | Körper, 77 SOMA-Gelenke, Kamera- und Weltkoordinaten, mit Contact/IK |
| `hands.npz`, `hands.pt` | Hände pro Frame |
| `motion_keys.json`, `hands_keys.json` | Aufbau der Dateien. Brauche ich für den Blender-Importer |
| `render_body/overlay.mp4`, `world.mp4` | Kontrollvideos |
| `job.json` | Rechenzeiten und VRAM-Spitze |
| `job.log` | komplettes Protokoll |

Mehrere Videos hintereinander, ohne jedes Mal neu zu mieten:

```bash
./vast_up.sh
./vast_run.sh video1.mp4
./vast_run.sh video2.mp4 10 30
./vast_down.sh        # nicht vergessen, sonst läuft die Abrechnung weiter
```

## Synchron mit dem Gesicht

Das Gesichts-Skript auf **dieselbe** Datei laufen lassen, die der Lauf zurückgibt:

```bash
python ~/code_local/facecap/video_to_arkit_csv.py vast/runs/<lauf>/clip_30fps.mp4 clip_face.csv
```

Dann gilt: Zeile n der CSV = Frame n in `motion.npz` = Frame n in `hands.npz`, alles bei 30 fps.

## Grenzen und offene Punkte

- **60 Sekunden pro Lauf.** Das ist eine Grenze von GEM-X. Längere Videos in Stücken rechnen.
- **Eine Person.** Verfolgt wird die Person mit der größten Fläche im Bild.
- **Hände sind nicht Teil des Bewegungsmodells.** Sie werden pro Frame geschätzt (Profil `exo`, Sicht von außen) und danach geglättet. NVIDIA hat das Hand-Modell vor allem für die Ich-Perspektive gebaut. Wie gut es bei kleinen Händen in einer Ganzkörper-Aufnahme ist, zeigt erst der Test.
- **Kamera.** Standard ist `static` (feste Kamera). Bei leicht bewegter Kamera `CAMERA_MODE=background` in `config.env`.
- **Detektor auf der GPU.** Das Image tauscht `onnxruntime` gegen `onnxruntime-gpu`. `run_clip.sh` prüft auf der Instanz, ob der Personen-Detektor wirklich auf der GPU läuft, und schreibt das Ergebnis ins Log (`[run] Detektor: cuda`) und in `job.json` (`detector_device`). Klappt es nicht, rechnet er auf der CPU weiter (viele Minuten pro Clip). `DETECTOR=cuda` in `config.env` bricht stattdessen ab, `DETECTOR=cpu` erzwingt die CPU.
- **VRAM.** Die Suche verlangt 20 GB als Reserve. `job.json` zeigt nach dem ersten Lauf, wie viel wirklich gebraucht wurde. Danach `gpu_ram` in `config.env` senken.
- **Noch nicht gebaut:** der Blender-Importer (`.npz` auf die Fox-Girl-Bones) und das Anhängen der Hände an die Handgelenke des Körpers.
- **Ungeprüft:** Spaltennamen der vast.ai-Suche, das Verhalten von SSH im eigenen Image, Namen der Dateien auf Hugging Face (aus `docs/PRETRAINED_MODELS.md` übernommen), Laufzeit des CPU-Renderers. Schlägt das Rendern fehl, bleiben die Ergebnisse gültig. Mit `RENDER=0` lässt es sich abschalten.

## Wenn etwas hängt

- `./vast_down.sh` zerstört die vermerkte Instanz. Zeigt es einen Fehler, auf https://cloud.vast.ai/instances/ nachsehen und dort löschen.
- `vast/runs/<lauf>/job.log` enthält die Ausgabe von der Instanz.
- Direkt auf die Instanz: `./vast_up.sh` gibt am Ende den fertigen `ssh`-Befehl aus.
