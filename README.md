# Nikaido Inspector 0.0.2

Capturador local y sin servidores para identificar las pestañas y eventos reales

## Hallazgos de 0.0.1


## Qué hace 0.0.2

- Instala hooks con Objective-C Runtime, sin Substrate ni ElleKit.
- Registra la lista real de pestañas cuando YouTube entrega el renderer.
- Registra cada toque y cambio de `selectedPivotIdentifier`.
- Añade un botón flotante **N** para exportar:
  - `NikaidoPivotEvents.txt`
  - `NikaidoPivotEvents.json`
- Guarda el reporte después de cada evento para no perderlo si la app se cierra.


## Compilar

Sube el contenido a GitHub y ejecuta **Actions → Build Nikaido Inspector → Run workflow**. El artefacto se llama `NikaidoInspector-0.0.2`.
