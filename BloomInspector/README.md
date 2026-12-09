# BloomInspector 0.1.0-alpha.1

Tweak experimental de diagnóstico pasivo para un guest seleccionado en Bloombox. No modifica fechas, no impide borrados y no transmite información.

## Activación
1. Respalda los datos del guest antes de abrirlo.
2. Coloca BloomInspector.dylib en un grupo de tweaks **exclusivo** para el guest, nunca global.
3. En Documents del contenedor del guest crea BloomInspector.enable, con el bundle ID exacto del guest como único texto. Sin esta autorización no instala hooks. Si Bloombox presenta el ID del host o el directorio del host, no se activa.
4. Abre el guest y busca Documents/BloomInspector.jsonl. Exporta manualmente ese archivo después de revisarlo. Elimina el marcador y reinicia el guest para desactivar.

## Qué registra
- Consultas a NSDate.date, muestreadas.
- Intentos y resultados de borrado mediante NSFileManager.
- Categorías de preferencias relacionadas con fechas (sin valores).
- Hosts de solicitudes NSURLSession compatibles (sin URL completa, credenciales ni cuerpo).
- Trazas limitadas de llamadas. Los nombres relativos de archivos pueden ser privados; revisa el reporte antes de compartirlo.
- Máximo 2 MiB de registro; no se envía nada a la red.

## Límites
No observa código POSIX/C++/Swift que no pase por los métodos instrumentados, ni el Android invitado directamente. No es un antivirus ni un sandbox. No garantiza la conservación de datos. Compatibilidad con el guest desconocido y el runtime Bloombox aún sin validar. El tweak requiere inyección y firma compatibles; no modifica los permisos del dispositivo.

## Compilar
En macOS con Xcode: `bash BloomInspector/build.sh`. Resultado: `BloomInspector/dist/BloomInspector.dylib`, sin firma de distribución. No hace falta el IPA original para compilar.
