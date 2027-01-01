# Plan: avisos y respuestas por WhatsApp (Whapi)

## Propósito

Que la torre te escriba por WhatsApp cuando un agente te necesita, y que puedas contestarle desde ese mismo chat, sin instalar nada en el celular ni abrir ninguna página. Este documento es la historia y el plan; todavía no hay nada construido. Complementa a la [web móvil](movil.md), no la sustituye.

Estado: **propuesta**. Hay tres decisiones de la persona sin tomar (abajo) y una comprobación pendiente contra la documentación de Whapi.

## Historia

Como persona que dirige agentes desde su ordenador, quiero recibir en mi WhatsApp un aviso cuando un agente pregunta, se bloquea o termina, y poder contestarle o detenerlo respondiendo al mensaje, para seguir el trabajo desde el teléfono que ya uso, con mi propio número.

Cada persona usa **su** cuenta de Whapi y **su** número: la torre no comparte un número entre usuarios ni pasa por un servicio de Dixi.

## Cómo queda para quien lo usa

1. En el panel: **Ajustes › Celular › WhatsApp**. Pegas tu token de Whapi y el número al que quieres que te escriba (puede ser el tuyo).
2. «Probar»: la torre te manda un mensaje de prueba con un código; lo contestas desde WhatsApp y el canal queda verificado.
3. Desde ahí, cuando un agente te necesita, llega un mensaje: proyecto, agente y qué pide.
4. Contestas en el chat. Respondiendo al mensaje de un agente, el texto le llega a ese agente. También hay órdenes cortas: `agentes`, `parar <agente>`, `seguir <agente>`, `sí` / `no` a una aprobación.
5. Para apagarlo: el interruptor de esa misma sección, o borrar el token.

## Qué se puede hacer por WhatsApp

Mismos criterios que la tabla de permisos de la web móvil:

| Acción | Por defecto | Por qué |
|---|---|---|
| Recibir avisos (pregunta, bloqueado, terminado) | Sí | Es el uso básico |
| Contestar a un agente | Sí | «Seguir trabajando» |
| Aprobar o rechazar lo que pide, detener, reanudar | Sí | |
| Ver la lista de agentes y su estado | Sí | Solo lectura |
| Ver la consola completa | No | No cabe en un chat; para eso está la web móvil |
| Lanzar un agente nuevo | No, al principio | Se decide después de usar lo demás |
| **Integrar PR**, Shell, editar archivos, cambiar Ajustes | **Nunca** | Igual que en la web móvil; integrar despliega a producción |

## Arquitectura

```
agente ──estado──> torre ──HTTPS saliente──> Whapi ──> WhatsApp de la persona
                     ▲                          │
                     └──── sondeo saliente ─────┘   (respuestas)
```

- **Todo sale de la torre; nada entra.** La torre envía los avisos y **consulta** a Whapi cada pocos segundos si hay mensajes nuevos. No se abre ningún puerto ni se publica un webhook: el ordenador sigue sin ser alcanzable desde internet.
- **Módulo nuevo y separado** (`whatsapp.py`), apagado por defecto, con la librería estándar. No comparte rutas con el panel ni con la puerta móvil.
- **El token** se guarda fuera del repositorio, en la carpeta de datos de la torre, con permisos `600`, igual que el resto de credenciales. El panel nunca lo devuelve: solo dice si hay uno guardado.
- **A qué agente va una respuesta**: la torre guarda el identificador de cada aviso que envía; una respuesta citando ese mensaje va a ese agente. Sin cita, la torre pregunta a cuál si hay más de uno esperando.
- **Textos** de los mensajes en los catálogos `es` y `en`, con el idioma de la torre.

**Por comprobar antes de construir** (primera entrega): que la API de Whapi permite leer los mensajes entrantes por consulta, sin webhook, y sus límites de frecuencia. Si solo ofreciera webhook, hay que decidir entre un túnel saliente o dejar el canal solo para avisos.

## Seguridad: qué puede salir mal y qué lo frena

| Riesgo | Freno |
|---|---|
| Alguien que no eres tú escribe al número y manda sobre tus agentes | Solo se aceptan mensajes del número verificado en el paso «Probar»; todo lo demás se ignora y se registra |
| Un mensaje reenviado o un texto pegado trae órdenes | Solo cuentan los mensajes escritos por el número verificado en el chat con la torre; el contenido citado o reenviado es dato, no orden |
| El contenido de los agentes pasa por terceros (Whapi y WhatsApp) | **Decisión de la persona** (abajo): avisos sin contenido, o con el texto de la pregunta. Nunca se envía la consola |
| Se filtra el token de Whapi | Archivo `600` fuera del repo; nunca en registros ni en la respuesta del panel; se puede borrar desde Ajustes. Con el token alguien podría leer y enviar en ese WhatsApp: lo dice la pantalla antes de guardarlo |
| Celular perdido | Apagar el canal desde el panel; el canal no permite integrar, Shell ni Ajustes |
| Whapi o WhatsApp bloquean el número por mensajes automáticos | Tope de mensajes por hora, agrupar avisos seguidos, sin reintentos en ráfaga |
| Aprobar algo por error con un «sí» suelto | Un «sí» solo vale como respuesta citando el aviso de esa aprobación, y caduca |
| La torre se queda consultando sin fin con el canal roto | Espera creciente y aviso en el panel; el canal se apaga solo tras fallos repetidos de autenticación |

Antes de publicar se hace una revisión de seguridad del diff (`/security-review`).

## Entregas

| Entrega | Qué trae | Se puede probar |
|---|---|---|
| **W0. Comprobación** | Leer la documentación de Whapi: envío, lectura por consulta, límites. Se anota aquí el resultado | Sin código |
| **W1. Avisos** | Guardar token y número, «Probar», y avisos salientes de pregunta, bloqueado y terminado | Con una cuenta real de Whapi, por la persona |
| **W2. Respuestas** | Consulta de entrantes, verificación del remitente, responder a un agente citando su aviso | Igual |
| **W3. Órdenes** | `agentes`, `parar`, `seguir`, `sí` / `no` | Igual |
| **W4. Manual y revisión** | Sección del manual en `es` y `en`, y revisión de seguridad | |

Cada entrega lleva sus pruebas primero, con un Whapi simulado en local: las pruebas no usan una cuenta real ni la red.

## Decisiones de la persona

1. **Qué lleva el aviso.** (a) Sin contenido: «el agente X de tal proyecto te necesita», y el detalle se ve en la web móvil o el ordenador. (b) **Recomendada:** el texto de la pregunta del agente, recortado, para poder contestar desde el chat; nunca la consola. (c) Elegible por proyecto.
2. **Aprobar por WhatsApp.** Si un «sí» en el chat puede aprobar lo que pide un agente, o si WhatsApp queda solo para contestar texto y detener. Recomendada: sí, citando el aviso.
3. **Solo Whapi, o un canal genérico.** Recomendada: empezar solo con Whapi, con el envío y la lectura detrás de una interfaz pequeña, para poder añadir después la API oficial de WhatsApp o Telegram sin rehacer lo demás.

## Lo que no entra

- Un número de WhatsApp compartido o un servicio de Dixi: cada persona trae su cuenta.
- Grupos: solo el chat directo con el número verificado.
- Audios, imágenes y archivos: solo texto.

## Links

- [movil.md](movil.md): la web móvil emparejada, que sigue siendo la forma de ver la consola.
- [Manual, sección del celular](manual.es.md#12-usar-dixi-tower-desde-el-celular).
