# PhoneCam

iPhone-Kamera -> PC (ohne Wasserzeichen), mit wenig Delay, nutzbar in OBS.
Die App sendet JPEG-Bilder direkt per TCP (kein Browser, kein Umweg) an `phonecam_receiver.py` auf dem PC.

## IPA bauen (wie bei FitnessFlow, ohne Mac)
1. Den **Inhalt** dieses Ordners in ein neues GitHub-Repo pushen (inkl. `.github/`).
2. GitHub -> Actions -> **Build unsigned iPhone IPA** -> Run workflow.
3. Artifact `PhoneCam-unsigned-ipa` herunterladen, mit Sideloadly / AltStore / SideStore aufs iPhone installieren.

(Mit Mac: `brew install xcodegen && xcodegen generate`, dann `PhoneCam.xcodeproj` in Xcode oeffnen.)

## Benutzen
1. PC: `pip install aiohttp` und `python phonecam_receiver.py`
2. iPhone (gleiches WLAN): App oeffnen, Kamera erlauben, "Lokales Netzwerk" erlauben,
   PC-IP eintragen (steht im Terminal), Port 5000, **Verbinden**. Handy quer halten (Kamera-Seite links).
3. OBS: Quelle -> Browser -> `http://localhost:8080/view` (1280x720)
   oder Medienquelle -> `http://localhost:8080/stream.mjpg`.

Tipp fuer minimalen Delay: iPhone per USB-Kabel anschliessen und "Persoenlicher Hotspot" einschalten,
dann die IP des PCs im Hotspot-Netz (meist 172.20.10.x) verwenden. Oder 5-GHz-WLAN nutzen.
