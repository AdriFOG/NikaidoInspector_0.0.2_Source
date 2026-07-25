# Análisis estático del objetivo

Archivos revisados localmente:

- Bundle ID: `com.google.ios.youtube`
- Ejecutable: `YouTube`
- Versión: `21.29.3`
- Versión mínima de iOS: `16.0`
- Formato: Mach-O 64-bit ARM64
- Tamaño del ejecutable: `211,205,216` bytes
- `LC_ENCRYPTION_INFO_64.cryptid`: `0` (desencriptado)
- SHA-256 del ejecutable: `652f6ad23a979c307bd53c38dfe4231836f13c8606ff4a8a2892fb2c34564d1a`
- SHA-256 del Info.plist: `8707dcb5edfd1026f34f2dca3f761e769ab7e3b0207c8d5f2d4d2b982f5d81d2`

Clases relacionadas con la barra inferior encontradas como cadenas dentro del ejecutable:

- `YTAppPivotBarController`
- `YTPivotBarViewController`
- `YTPivotBarProvider`
- `YTPivotBarItem`
- `YTPivotBarView`
- `YTPivotBarRenderer`
- `YTPivotBarItemView`
- `YTPivotBarAvatarItem`
- `YTPivotBarIndicatorView`
- `YTPivotBarNavigationCommandHandlerImpl`
- `YTPivotBarCustomizationConfig`

Selectores/cadenas relevantes encontrados:

- `refreshPivotBar`
- `removePivotBarProviderObserver:`
- `didTapAlreadySelectedPivotBarItem:withViewControllers:animated:`
- `hasPreviousSelectedPivotBarItem`
- `minimalPivotBar`
- `offlinePivotBar`

Estos nombres son pistas estáticas. El inspector runtime determinará qué métodos pertenecen realmente a cada clase y sus firmas.
