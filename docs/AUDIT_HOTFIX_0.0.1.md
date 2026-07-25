# Hotfix de auditoría binaria 0.0.1

El segundo workflow compiló, enlazó, firmó y empaquetó correctamente. El fallo ocurrió en una comprobación posterior:

```text
/Library/MobileSubstrate/DynamicLibraries/NikaidoInspector.dylib
```

En la salida de `otool -L`, esa primera entrada es `LC_ID_DYLIB`: la identidad de la propia biblioteca, no una dependencia que se cargue.

La auditoría corregida:

1. Conserva `otool -L` como informe completo.
2. Extrae solamente comandos `LC_LOAD_DYLIB`, `LC_LOAD_WEAK_DYLIB`, `LC_REEXPORT_DYLIB` y `LC_LOAD_UPWARD_DYLIB`.
3. Revisa símbolos indefinidos mediante `nm -u`.
4. Falla únicamente si aparece una dependencia o símbolo real de Substrate/ElleKit.
