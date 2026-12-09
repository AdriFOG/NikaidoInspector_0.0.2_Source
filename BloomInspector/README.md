# BloomInspector 0.1.0-alpha.5 — Twoyi

Solo app.twoyi. Retira Alpha 3 antes de cargar Alpha 5 en una carpeta de tweaks exclusiva. Respalda los datos antes de probar.

## Diagnóstico de licencia
1. Abre Twoyi y activa BI si está azul.
2. Toca BI → Iniciar diagnóstico de licencia (2 min). La bolita naranja confirma la captura.
3. Abre Manager, introduce tu licencia legítima y reproduce el error.
4. BI → Terminar y exportar diagnóstico. Si se agota el tiempo, selecciona Exportar diagnóstico de licencia.
5. Comparte únicamente BloomInspector-license-alpha5-*.json después de revisarlo.

Captura local, temporal, limitada a 128 eventos de red más inicio/fin. Registra solicitudes NSURLSession con completion handler observables, estado HTTP, códigos de error de dominios conocidos y tiempo desde la creación de la tarea hasta su respuesta (no necesariamente latencia de red). Los hosts de twoyi.app se reconocen; otros nombres y subdominios se ocultan. No registra claves, rutas de URL, consultas, encabezados, cuerpos, mensajes de error, ni identificadores del dispositivo. Compara únicamente si el ID de proveedor de iOS cambia dentro de la misma captura; no demuestra qué ID usa Twoyi. Durante la captura se pausa el registro general. No modifica solicitudes, respuestas, validaciones ni fechas. No se comunica con servidores propios.

Limitaciones: no cubre conexiones nativas, sesiones con delegado o métodos que evitan los hooks; solicitudes iniciadas antes de la captura y respuestas posteriores al cierre pueden faltar. HTTP 200 no prueba que una licencia sea válida; ausencia de eventos no prueba validación local. El reporte queda en memoria hasta exportarlo, y se pierde al cerrar la app. Alpha 3 conserva inventario de archivos y diagnóstico general; no hay copia de seguridad/restauración funcional.

Compila con bash BloomInspector/build.sh en macOS con Xcode. Output: BloomInspector/dist/BloomInspector.dylib.

## Binary Inspector (Alpha 5)
BI → Analizar ejecutable Twoyi. BI morado mientras lee, verde al terminar. Volver al menú → Exportar reporte binario. Solo lee el ejecutable dentro del bundle identificado; no copia el binario. Incluye versión, tamaño, SHA-256 si la lectura es completa, encabezado Mach-O de 64 bits, bibliotecas enlazadas, tamaños de segmentos y presencia de términos públicos de motores gráficos y marcadores PEM. No incluye cadenas arbitrarias, contenidos de certificados, claves, símbolos ni direcciones. No altera licencias, tráfico ni ejecutable. Los marcadores no demuestran que un componente esté operativo ni que exista validación local.
Lectura en cola de baja prioridad con buffer de 512 KiB + 64 bytes, límite 1 GiB o 75 segundos, JSON de hasta 128 KiB. Si se cierra la app durante el análisis puede no guardarse el reporte. Mach-O universal no se analiza por slices. Se conserva el reporte anterior hasta obtener uno nuevo; no se toca el sistema Android. No hay backup automático.
