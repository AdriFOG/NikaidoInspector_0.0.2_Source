# Build hotfix 0.0.1

El primer workflow compiló y enlazó correctamente la dylib, pero falló durante la firma temporal de Theos porque el runner de macOS no incluía `ldid` en el PATH.

Corrección aplicada:

```bash
brew install ldid dpkg
command -v ldid
command -v dpkg-deb
```

La firma que realiza `ldid` en esta etapa no instala nada ni sustituye la firma final de la IPA. Solo permite que Theos termine de preparar la dylib y construir el paquete `.deb`. La IPA completa deberá firmarse de nuevo después de inyectar el tweak.
