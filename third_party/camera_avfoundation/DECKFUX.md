# camera_avfoundation mit Deckfux-Änderung / with Deckfux patch

Kopie von `camera_avfoundation` 0.10.3 (pub.dev, BSD-3-Clause, siehe
`LICENSE`), ohne Beispiel und Tests. Deckfux bindet sie über
`dependency_overrides` in `pubspec.yaml` ein.

Copy of `camera_avfoundation` 0.10.3 (pub.dev, BSD-3-Clause, see `LICENSE`),
without example and tests. Deckfux uses it through `dependency_overrides` in
`pubspec.yaml`.

Die Änderung / The patch (marked `Deckfux` in the code):

- `CameraPlugin.swift`: Kanal `deckfux/camera_photo` mit `setFullResolution`
  (bool) und `largestPhotoSize` ([Breite, Höhe] oder null).
- `DefaultCamera.swift`: Mit voller Auflösung richtet die Kamera beim Start
  `AVCapturePhotoOutput.maxPhotoDimensions` auf das größte Foto des Formats
  ein (48 MP beim iPhone 14 Pro, ab iOS 16) und nimmt Fotos in dieser Größe
  auf. Ohne bleibt alles wie im Original.
  With full resolution the camera sets `maxPhotoDimensions` to the largest
  photo of the active format when it starts (48 MP on an iPhone 14 Pro, iOS
  16 or later) and takes photos at that size. Without it, nothing changes.
