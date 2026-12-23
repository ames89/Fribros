# Frisbros

Abrir `project.godot` con Godot 4.8 y presionar F5.

- `flight.gd`: física del disco. Las constantes de arriba son las perillas para ajustar.
- `rally.gd`: reglas del partido, rival y personaje automático. Arriba están las perillas de dificultad.
- `main.gd`: trazo, cámara y dibujo.
- `sounds.gd`: sonidos generados por código.
- Pruebas: `godot --headless --path . -s tests/flight_test.gd` y `tests/rally_test.gd`
- Web: `godot --headless --path . --export-release Web build/web/index.html`

Fuente: Lilita One (licencia en `fonts/OFL.txt`).

## Publicar

Cada cambio en `main` publica el juego en https://ames89.github.io/Frisbros/ (ver `.github/workflows/pages.yml`).
