# Hallazgos del reporte 0.0.1

Objetivo observado: YouTube `21.29.3`, bundle `com.google.ios.youtube`.

## Cadena de datos

`YTIPivotBarRenderer.itemsArray`
→ `YTIPivotBarSupportedRenderers`
→ `yt_pivotBarItem` / `pivotBarItemRenderer`
→ `YTIPivotBarItemRenderer`
→ `pivotIdentifier`, `title`, `targetId`, `navigationEndpoint`

## Cadena de interacción

`YTPivotBarItemView.didTapButton`
→ `YTPivotBarViewController.didTapItemWithRenderer:`
→ `YTAppPivotBarController.pivotBarViewController:didTapItemWithRenderer:`
→ navegación de la pestaña.

## Objetivo de 0.0.2

Capturar los identificadores y destinos reales de Inicio, Shorts, Suscripciones y Tú antes de construir una pestaña propia.
