<p align="center"><img src="docs/brand/logo-512.png" width="96" alt="TupuCash"></p>

<h1 align="center">TupuCash</h1>

<p align="center">Contabilidad personal para Android: rápida, privada y sin cuentas de usuario.<br>
Tus datos se guardan en tu móvil, no en la nube de nadie.</p>

<p align="center"><a href="../../releases/latest"><b>⬇ Descargar la última versión</b></a></p>

---

## Estado

| Parte | Estado |
|---|---|
| **App Android** | ✅ Disponible (0.8.7) |
| **Servidor autoalojable** (sincronizar entre móviles y compartir huchas) | 🚧 En desarrollo |
| **Cliente web** | 🚧 En desarrollo |

Hoy la app funciona sola, sin servidor y sin registrarse. Cuando el servidor esté listo podrás montarlo en tu propia
máquina para tener tus datos en varios dispositivos y compartir una hucha con otras personas.

## Capturas

Con datos de demostración.

<table>
<tr>
<td align="center"><img src="docs/screenshots/01-hoy.png" width="220" alt="Hoy"><br><sub>Hoy</sub></td>
<td align="center"><img src="docs/screenshots/05-importe.png" width="220" alt="Apuntar"><br><sub>Apuntar</sub></td>
<td align="center"><img src="docs/screenshots/06-saldo.png" width="220" alt="Saldo"><br><sub>Saldo</sub></td>
</tr>
<tr>
<td align="center"><img src="docs/screenshots/08-presupuesto.png" width="220" alt="Presupuesto"><br><sub>Presupuesto</sub></td>
<td align="center"><img src="docs/screenshots/09-informes.png" width="220" alt="Informes"><br><sub>Informes</sub></td>
<td align="center"><img src="docs/screenshots/13-fondo.png" width="220" alt="Fondo de inversión"><br><sub>Inversiones</sub></td>
</tr>
<tr>
<td align="center"><img src="docs/screenshots/02-calendario.png" width="220" alt="Calendario"><br><sub>Calendario</sub></td>
<td align="center"><img src="docs/screenshots/15-deudas.png" width="220" alt="Deudas"><br><sub>Deudas</sub></td>
<td align="center"><img src="docs/screenshots/12-mas.png" width="220" alt="Más"><br><sub>Más</sub></td>
</tr>
</table>

## Qué puedes hacer

**Apuntar**
- Gastos, ingresos y transferencias en pocos toques, con un teclado que también suma y resta.
- Dividir un pago entre varias categorías, añadir comercio, etiquetas y la foto del ticket.
- Programar recibos, nómina o cualquier cosa que se repita (con hora si quieres) y recibir avisos.
- Cada categoría puede tener su cuenta por defecto.

**Organizar**
- Varias **huchas** (personal, pareja, negocio…), cada una con sus cuentas, categorías y color.
- Saldo por secciones, buscador, papelera de 30 días y conciliación con el extracto del banco.
- Deudas con personas y préstamos con su cuadro de amortización.

**Entender tu dinero**
- Presupuesto por categoría con lo que te queda cada mes.
- 15 informes: gastos por categoría, evolución, flujo de caja, tasa de ahorro, patrimonio, inversiones… Cada uno
  explica cómo leerlo. Se exportan a PDF, CSV o QIF.

**Inversiones y cripto**
- Fondos, ETF y cripto por participaciones o unidades, con precios automáticos y rentabilidad.
- Apuntar en la moneda de la cripto (0,0001 BTC) guardando también su valor en euros de ese día.
- Aportaciones periódicas y carteras con varias posiciones.

**Tus datos**
- Importa desde **Money Pro, Monefy, Bluecoins, Firefly III** o extractos del banco (**CSV, OFX, QIF**).
- Copia de seguridad automática en el móvil y en Google Drive (o donde elijas), y exportación completa.
- Bloqueo con PIN o huella y modo privado para ocultar los importes.

**Cómoda de usar**
- Tutoriales guiados sobre la propia app, tema claro y oscuro, modo sencillo, español e inglés, móvil y tablet.

## Instalar

1. Descarga la APK desde **[Releases](../../releases/latest)**:
   - `TupuCash-<versión>-arm64.apk` → la mayoría de móviles.
   - `TupuCash-<versión>-universal.apk` → si la anterior no se instala.
2. Ábrela en el móvil y permite instalar desde tu navegador o gestor de archivos.

**Actualizar:** la propia app avisa cuando hay una versión nueva y la instala encima, sin perder datos.
Se configura en *Más → Ajustes → Actualizaciones* (al abrirla, cada día, semana, mes o solo a mano).
La comprobación solo consulta la lista pública de versiones de este repositorio.

## Privacidad

- Sin registro, sin anuncios y sin estadísticas de uso.
- Todo se guarda en el móvil. La app solo se conecta a internet para los precios de fondos y cripto (Yahoo Finance
  y CoinGecko), los tipos de cambio y, si lo tienes activado, para comprobar si hay versión nueva.

## Compilar

Requisitos: Flutter 3.50 o superior, Android SDK y Java 17.

```sh
cd app
flutter pub get
dart run build_runner build      # código generado de la base de datos (drift)
flutter test                     # tests
flutter build apk --release      # sin android/key.properties se firma con la clave de depuración
```

## Licencia

Código bajo [Apache-2.0](LICENSE). Fuente Plus Jakarta Sans bajo [OFL](app/assets/fonts/OFL.txt).

El nombre «TupuCash» y su logo no están cubiertos por la licencia: los forks deben usar un nombre e iconos propios.
