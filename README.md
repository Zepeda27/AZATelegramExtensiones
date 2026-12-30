# AZA Telegram Extensiones

Hace que **Compartir** encuentre tu cuenta en un Telegram o Swiftgram re-firmado. **Versión de prueba.**

## Requisitos

- Un certificado con **App Groups**. Sin ellos, las extensiones no pueden funcionar.
- Un perfil que cubra también la extensión, y un IPA que conserve sus extensiones al firmar.

## Instalación

1. Inyecta `AZATelegramExtensiones.dylib` en la app **y** en la extensión de Compartir.
2. Firma, instala y abre la app: sale un informe con el resultado.
3. Comparte algo desde otra app.

Cuatro dedos en la pantalla durante un segundo vuelven a mostrar el informe.

## A tener en cuenta

- La primera vez mueve los datos de Telegram a la carpeta compartida y deja un enlace en el sitio de antes. No copia ni borra nada.
- Los datos quedan en el App Group. Si borras la app pero sigue instalada otra con el mismo grupo, pueden no borrarse: **cierra la sesión antes de borrarla**.
- Solo actúa en Telegram y Swiftgram. No lo inyectes en WhatsApp ni en otras apps (la 0.1.0 no tenía esa protección).
- No recupera las notificaciones nativas ni Siri.

## Compilar

**Actions → Compilar dylib → Run workflow.** El dylib sale en Releases.
