# Recursos y licencias del frontend

- **Fuentes**: Inter y Plus Jakarta Sans, distribuidas con los paquetes `@fontsource-variable/inter` y `@fontsource-variable/plus-jakarta-sans` (licencia SIL Open Font License 1.1; el texto completo está en el `LICENSE` de cada paquete dentro de `node_modules`). Se cargan localmente, sin CDN.
- **Iconos** (`src/app/shared/ui/icon.ts`): trazos geométricos simples dibujados para este proyecto (incluidos los de impresora y asamblea). No se copiaron de bibliotecas de terceros.
- **Logo e ilustración del login** (`src/app/shared/ui/brand.ts`): recreados a partir de los SVG incluidos en el HTML de referencia aprobado, generado con la herramienta de diseño del proyecto. La procedencia y los derechos de ese material los confirma el responsable del diseño.
- **Dependencias de código**: Angular, RxJS y TypeScript (MIT); sus licencias se extraen en `3rdpartylicenses.txt` durante el build de producción.
