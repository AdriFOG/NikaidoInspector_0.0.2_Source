# BloomInspector 0.1.0-alpha.2

Diagnóstico pasivo de un guest seleccionado. Importa el dylib en una carpeta exclusiva de tweaks, nunca global; asigna esa carpeta al guest y comprueba que el cargador de tweaks no esté deshabilitado. Respalda datos antes de abrir el guest.

Al iniciar, la bolita azul BI confirma que la biblioteca llegó a la interfaz. Tócala y elige Activar diagnóstico. La bolita verde indica que hay hooks instalados. Puedes exportar BloomInspector.jsonl desde el mismo panel. Guarda el consentimiento local para próximos arranques; desactívalo desde el menú y reinicia. Revisa el reporte antes de compartirlo. No borra ni cambia la fecha, ni bloquea operaciones ni envía información.

Registra consultas muestreadas de NSDate.date, borrados NSFileManager, categorías de preferencias y hosts de solicitudes NSURLSession; no registra valores de preferencias ni cuerpos. Límite 2 MiB. No cubre todo el código C/C++/Swift ni el sistema Android invitado. No captura el arranque anterior a la aparición de UI. Si el bundle del guest no se distingue del host, no se activa. Sin prueba en dispositivo.

Compila con bash BloomInspector/build.sh en macOS + Xcode. El resultado es dist/BloomInspector.dylib dentro de BloomInspector; requiere firma/inyección compatible.
