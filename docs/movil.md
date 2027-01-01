# Plan: Dixi Tower en el celular

## Propósito

Seguir trabajando con los agentes desde el celular: ver qué hace cada uno, leer su consola, contestarle, aprobar o detener, y recibir un aviso cuando alguno te necesita. Este documento es el plan de construcción; amplía la sección «Móvil: control remoto» de [apps-nativas.md](apps-nativas.md).

Estado: **etapa 1 construida** (entregas 1a a 1e, en la rama principal). Cómo se usa está en el [manual](manual.es.md#12-usar-dixi-tower-desde-el-celular); este documento queda como registro del diseño. Falta probarlo con celulares reales.

## La idea en una frase

El celular **no corre agentes**: es un control remoto de la torre que ya corre en tu PC o Mac. Los agentes, tmux, git y el código siguen en el ordenador, que tiene que estar encendido.

## Qué se construye primero y qué después

| Etapa | Qué es | Necesita servidor de Dixi | Necesita cuenta |
|---|---|---|---|
| **1. Web móvil emparejada** (este plan) | Una página del panel hecha para el celular, que se instala como app desde el navegador. Se liga al ordenador con un código QR | No | No (solo la red privada, ver abajo) |
| **2. Cuenta y relé** (después, decisión aparte) | Te registras y la PC y el celular se encuentran por un servicio de Dixi, desde cualquier red | Sí | Sí |
| **3. Apps de las tiendas** (después) | App de iPhone y de Android que usan la misma API | No más que la etapa 2 | Las de Apple y Google para publicar |

La etapa 1 se hace de forma que las etapas 2 y 3 **reutilicen todo**: la misma API, las mismas credenciales por dispositivo y las mismas pantallas. La cuenta en la nube solo cambia el camino de red, no lo demás.

## Cómo queda para quien lo usa (etapa 1)

1. En el panel del ordenador: **Ajustes › Celular › Ligar un celular**. Aparece un código QR que vale 5 minutos.
2. Lo escaneas con la cámara. Se abre la página móvil y el celular queda ligado.
3. «Añadir a pantalla de inicio»: queda como una app, con su ícono.
4. Desde ahí: lista de agentes (primero los que te necesitan), consola en vivo, caja para escribir con teclas rápidas, y avisos.
5. Si pierdes el celular: **Ajustes › Celular › Quitar** ese dispositivo.

## Arquitectura

```
Celular (navegador o app instalada)
   │  HTTPS, por la red privada
   ▼
Puerta móvil  ── puerto propio, apagada por defecto ──┐
   │  credencial del dispositivo + permisos           │  mismo proceso
   ▼                                                  │  del panel
Funciones que ya existen en panel.py                  │
(lista ligera, consola, acciones, PR)  ◄──────────────┘
   ▼
tmux y agentes, en el ordenador
```

### 1. Puerta móvil: un segundo oyente, separado del panel

- El panel de hoy **no se toca**: sigue en `127.0.0.1:4310`, con su comprobación de `Host`, de `Origin` y su token de página.
- La puerta móvil es otro `Manejador`, en otro puerto (por defecto 4311), **apagada por defecto**. Se enciende al ligar el primer celular y se apaga al quitar el último.
- También escucha solo en `127.0.0.1`. Quien la publica hacia el celular es la red privada (ver «Camino de red»). Nunca `0.0.0.0`.
- Solo sirve rutas bajo `/m/`. No sirve el panel de escritorio, ni la pestaña Shell, ni la edición de archivos.

### 2. Camino de red (decisión de la persona)

| Opción | Cómo | A favor | En contra |
|---|---|---|---|
| **Tailscale (recomendada)** | Tailscale en el ordenador y en el celular; `tailscale serve` publica la puerta móvil en `https://<equipo>.<red>.ts.net`, solo para tus dispositivos | Sin puertos abiertos a internet; HTTPS con certificado válido sin que lo gestionemos (lo exige el navegador para instalar la app y para los avisos); gratis para uso personal; funciona fuera de casa | Hay que instalar Tailscale y tener su cuenta (de la persona) |
| Red local con TLS | La puerta escucha en la red de casa u oficina con un certificado propio | Sin terceros | Solo funciona en la misma Wi-Fi; el celular desconfía del certificado; instalar la app y los avisos fallan |
| Relé de Dixi (etapa 2) | La torre y el celular se conectan a un servicio nuestro | Sin instalar nada más | Es un servicio que operar; va en la etapa 2 |

La torre no depende de Tailscale en el código: acepta los nombres de equipo que se configuren (`Host` permitido) y un comando `dixi-tower celular` ayuda a publicarla y dice qué falta.

### 3. Credencial por dispositivo y emparejamiento

- **Ligar**: el panel local crea un código de un solo uso (128 bits, 5 minutos, 5 intentos). El QR lleva la dirección de la puerta móvil y el código en el fragmento de la URL (`#…`), que no viaja en registros ni en `Referer`.
- **Canje**: el celular cambia el código por una **credencial propia** de 256 bits. La torre guarda solo su hash (SHA-256) en `~/.agentes/dispositivos.json`, con permisos `0600`, junto con nombre, fecha de alta, último uso y permisos.
- **Uso**: en el navegador va como cookie `HttpOnly; Secure; SameSite=Strict`; en una app nativa futura, como cabecera `Authorization: Bearer`. Las escrituras exigen además `Origin` propio.
- **Nunca** se reutiliza el token de página del panel de escritorio.
- **Revocar**: desde Ajustes, por dispositivo. Efecto inmediato.
- **Registro**: cada acción hecha desde un celular queda en `~/.agentes/celular.log` (qué dispositivo, qué agente, qué acción; nunca el texto de la consola).

### 4. Qué puede hacer el celular (decisión de la persona)

| Acción | Por defecto | Por qué |
|---|---|---|
| Ver agentes, estado y consola | Sí | Es el uso básico |
| Escribir al agente, teclas rápidas, comandos «/» | Sí | «Seguir trabajando» |
| Aprobar o rechazar lo que pide, detener, reanudar | Sí | |
| Ver el PR y sus checks | Sí | Solo lectura |
| Lanzar un agente nuevo | Sí, en proyectos que ya existen | |
| **Integrar PR** | **No** | Integrar despliega a producción: se queda en el ordenador salvo que la persona lo active por dispositivo |
| Pestaña Shell | No | Es una terminal completa del ordenador |
| Editar archivos, cambiar Ajustes | No | |

Los permisos se guardan por dispositivo y la puerta móvil los comprueba en el servidor, no en la página.

### 5. API móvil (JSON, versión 1)

Todo bajo `/m/api/v1/`, con la credencial del dispositivo. Reutiliza funciones que ya existen.

| Ruta | Qué devuelve o hace | Se apoya en |
|---|---|---|
| `POST emparejar` | Canjea el código por la credencial | nuevo `celular.py` |
| `GET agentes` | Lista con estado, apodo, proyecto y «te necesita» | `ligero()`, `resumen()` |
| `GET agentes/<n>` | Ficha: rama, tarea, PR, último mensaje | `ficha()` en datos |
| `GET agentes/<n>/consola?desde=<marca>` | Texto de la consola; responde 304 si no cambió, y espera hasta 25 s si se pide (sondeo largo) | `terminal()` |
| `POST agentes/<n>/texto` · `tecla` · `detener` | Escribir, tecla (Enter, Esc, Ctrl-C, flechas, 1–9), detener | `accion()` |
| `GET agentes/<n>/pr` | PR de la rama y sus checks | `pr.estado()` |
| `POST agentes` | Lanzar un agente en un proyecto existente | `accion()` (lanzar) |
| `POST avisos/suscribir` | Alta de la suscripción de avisos del dispositivo | etapa 1d |

Las respuestas de error llevan una clave de catálogo, no texto fijo, para que cada cliente las traduzca.

### 6. Página móvil

- Rutas `/m/es/`, `/m/en/`, `/m/pt/`, `/m/fr/`, `/m/de/`, renderizadas en el servidor con los catálogos; `/m/` redirige según el idioma del navegador. No lleva `hreflang` ni sitemap: es una herramienta privada, no una página pública (igual que el panel).
- Pantallas: **Agentes** (primero los que te necesitan), **Consola** (texto en vivo, caja de escribir, fila de teclas rápidas, botón de dictado del teclado del sistema) y **PR**.
- Diseño para una mano: una columna, botones de 44 px, tema claro y oscuro, sin arrastrar paneles.
- **Instalable**: `manifest.webmanifest`, íconos y un service worker mínimo que guarda la carcasa (sin datos de agentes) para abrir al instante.

### 7. Avisos

- **Con la app abierta**: la página sondea `agentes` y avisa con sonido o vibración.
- **Con la app cerrada, sin servidor nuestro**: Web Push. La torre envía el aviso directamente al servicio de avisos del navegador (Apple o Google) con claves VAPID propias de cada torre; no pasa por Dixi. El aviso va **sin contenido** (no dice qué agente ni qué texto): al tocarlo, la app abre y lee el detalle por la red privada.
- **Por verificar antes de prometerlo** (prueba corta en la etapa 1d): que funciona en iPhone con la app instalada en la pantalla de inicio, y que la firma VAPID se puede hacer sin dependencias nuevas (con `openssl` del sistema). Si hiciera falta una biblioteca de criptografía, es una dependencia nueva y la decide la persona.
- La torre necesita salida a internet para enviar el aviso. Sin ella, solo hay avisos con la app abierta.

## Seguridad: qué puede salir mal y qué lo frena

| Riesgo | Freno |
|---|---|
| Celular perdido o robado | Revocar el dispositivo; la credencial no sirve en otro equipo sin la red privada; integrar PR y Shell apagados por defecto |
| Alguien adivina el código de emparejamiento | 128 bits, un solo uso, 5 minutos, 5 intentos y bloqueo |
| Robo de la credencial en tránsito | Solo HTTPS; cookie `HttpOnly` y `Secure` |
| Una web maliciosa actúa por ti (CSRF) | `SameSite=Strict`, comprobación de `Origin` y de `Host` |
| La puerta móvil abre un hueco al panel de escritorio | Proceso de rutas separado, puerto separado, apagada por defecto; no comparte token ni rutas |
| Texto de la consola en registros o avisos | Los registros guardan la acción, no el contenido; los avisos van vacíos |
| El agente lee instrucciones escritas desde el celular como si fueran datos | Igual que en el panel: lo que escribe la persona ligada es la persona; nada más cambia en las barreras del agente |

Antes de publicar la etapa 1 completa se hace una revisión de seguridad del diff (`/security-review`).

## Entregas

Cada una es un PR revisable (menos de 1 500 líneas de código), con sus pruebas antes que el código, y deja algo que se puede usar.

| # | Entrega | Qué deja funcionando | Pruebas |
|---|---|---|---|
| **1a** | `celular.py`: dispositivos, código de emparejamiento, credenciales, permisos y registro. Puerta móvil apagada por defecto con `POST emparejar` y `GET agentes` | Ligar un dispositivo con `curl` y leer la lista | Unitarias de caducidad, intentos, hash, revocación y permisos; que el panel de escritorio rechaza la credencial móvil y al revés |
| **1b** | Resto de la API: ficha, consola con sondeo largo, texto, tecla, detener, PR | Manejar un agente con `curl` | Contra una torre de prueba con tmux, como `tests/smoke.sh` |
| **1c** | Página móvil en 5 idiomas, sección **Ajustes › Celular** (QR, lista, quitar) y `dixi-tower celular` | Usarlo desde el celular por Tailscale | Catálogos completos, HTML de las tres pantallas, QR que decodifica a la URL esperada |
| **1d** | Instalable (manifest, íconos, service worker) y avisos (app abierta; Web Push si la prueba corta sale bien) | App en la pantalla de inicio, con avisos | Manifest válido; suscripción y envío contra un servicio de avisos simulado |
| **1e** | Manual en español e inglés, sección del sitio y fila de la comparativa («Control desde el móvil») | Documentado y anunciado | Pruebas del sitio |

El código QR se genera en la torre con un codificador propio y pequeño (sin dependencia nueva); debajo se muestra siempre la dirección y el código para escribirlos a mano.

## Decisiones de la persona

1. **Camino de red**: Tailscale (recomendado) u otro. Con Tailscale, la persona lo instala en el ordenador y en el celular con su cuenta.
2. **Permisos por defecto** de la tabla «Qué puede hacer el celular», sobre todo si «Integrar PR» se puede activar desde el celular.
3. **Etapa 2 (cuenta y relé)**: si se hace, dónde se aloja, quién lo opera, si es gratis o de pago y su aviso de privacidad. No bloquea la etapa 1.
4. **Etapa 3 (tiendas)**: una app por plataforma (SwiftUI y Kotlin) o una sola (Flutter o Kotlin Multiplatform), y la cuenta de desarrollador de Google.

## Qué queda para las etapas 2 y 3

- **Cuenta y relé**: un servicio al que la torre y el celular se conectan hacia fuera. Requisitos ya fijados: cifrado de extremo a extremo (el relé no puede leer la consola), cuentas con verificación de correo, y que ligar un dispositivo siga pasando por el ordenador. La API y las credenciales por dispositivo no cambian.
- **Apps de las tiendas**: clientes de la misma API con avisos nativos (APNs y FCM). Apple pide una cuenta de demostración para revisar la app.

## Links

- [apps-nativas.md](apps-nativas.md): plan general de las apps.
- [whatsapp.md](whatsapp.md): propuesta de avisos y respuestas por WhatsApp, como canal aparte.
- [usage.md](usage.md), sección «Panel security»: cómo se protege hoy el panel.
- [ROADMAP.md](../ROADMAP.md).
