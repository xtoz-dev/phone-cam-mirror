# PhoneCam

iPhone-Kamera -> PC (ohne Wasserzeichen), mit wenig Delay, als virtuelle Webcam oder OBS-Quelle.
Die App sendet JPEG-Bilder direkt per TCP an `phonecam_receiver.py` auf dem PC.

## IPA bauen (wie bei FitnessFlow, ohne Mac)
1. Den **Inhalt** dieses Ordners in ein GitHub-Repo pushen (inkl. `.github/`).
2. Actions -> **Build unsigned iPhone IPA** -> Run workflow.
3. Artifact `PhoneCam-unsigned-ipa` laden, mit Sideloadly / AltStore / SideStore installieren.

## Bildausrichtung
- **Auto**: folgt der Handy-Lage (hoch, quer, kopfueber) - Handy einfach drehen.
- **Hochformat / Querformat**: feste Ausrichtung.
- **Drehen**: dreht zusaetzlich um 90 Grad (falls das Bild doch mal verkehrt ist). **Spiegeln**: Seitenverkehrt.
- Die Vorschau in der App zeigt genau das Bild, das am PC ankommt.
- Die Handy-Bedienung bleibt im Hochformat; Auto-Drehung nutzt den Lagesensor (Hochformat-Sperre im
  Kontrollzentrum stoert nicht).

## PC
1. `install_pc.bat` ausfuehren (einmalig) und OBS Studio installieren.
2. `start_phonecam.bat` starten, IP in der App eintragen, Verbinden.
3. Als Webcam waehlen: "OBS Virtual Camera" (Discord, Zoom, Teams, Chrome ...).
   In OBS selbst lieber Browser-Quelle `http://localhost:8080/view` nehmen.
