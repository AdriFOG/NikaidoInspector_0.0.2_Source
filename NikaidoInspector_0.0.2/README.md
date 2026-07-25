# Nikaido Inspector 0.0.2

Capturador local y sin servidores para identificar las pestañas y eventos reales de la barra inferior de **YouTube iOS 21.29.3**.

## Hallazgos de 0.0.1

El primer reporte confirmó:

- `YTIPivotBarRenderer.itemsArray` contiene los elementos de la barra.
- `YTIPivotBarSupportedRenderers.yt_pivotBarItem` permite obtener el renderer efectivo.
- `YTIPivotBarItemRenderer` expone `pivotIdentifier`, `title`, `targetId` y `navigationEndpoint`.
- `YTPivotBarViewController` expone `selectedPivotIdentifier`, `setRenderer:` y `didTapItemWithRenderer:`.
- `YTAppPivotBarController` recibe el toque final y abre los controladores correspondientes.

## Qué hace 0.0.2

- Se carga únicamente en `com.google.ios.youtube`.
- Instala hooks con Objective-C Runtime, sin Substrate ni ElleKit.
- Registra la lista real de pestañas cuando YouTube entrega el renderer.
- Registra cada toque y cambio de `selectedPivotIdentifier`.
- Añade un botón flotante **N** para exportar:
  - `NikaidoPivotEvents.txt`
  - `NikaidoPivotEvents.json`
- Guarda el reporte después de cada evento para no perderlo si la app se cierra.

## Prueba exacta

1. Inyecta el `.deb` en una IPA limpia de YouTube 21.29.3.
2. Abre YouTube.
3. Cuando aparezca la alerta, pulsa **Comenzar captura**.
4. Toca una vez, en este orden: **Inicio → Shorts → Suscripciones → Tú**.
5. Pulsa el botón flotante **N**.
6. Comparte ambos reportes.

## Qué no hace

- No modifica la barra inferior.
- No añade una pestaña todavía.
- No descarga contenido.
- No accede a cuentas, cookies, tokens o contraseñas.
- No realiza conexiones de red.

## Compilar

Sube el contenido a GitHub y ejecuta **Actions → Build Nikaido Inspector → Run workflow**. El artefacto se llama `NikaidoInspector-0.0.2`.
