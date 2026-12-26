// Service worker de la página móvil de Dixi Tower (alcance /m/).
// Hace tres cosas: guarda la carcasa (página, código, estilos e íconos, que no llevan datos) para abrir
// al instante o sin red; muestra el aviso cuando la torre lo manda; y abre la app al tocarlo.
// Nunca guarda ni responde nada de la API: los datos de los agentes solo viven en la pestaña abierta.
// El aviso llega vacío; el texto que se muestra es fijo y lo deja aquí la página, en su idioma.
'use strict';
var CARCASA = 'dixi-movil-carcasa-1', TEXTOS = 'dixi-movil-textos', LLAVE = '/m/_textos';
var ES_CARCASA = /^\/m\/([a-z]{2}\/|app\.js|app\.css|icono-\d+\.png)$/;

self.addEventListener('install', function () { self.skipWaiting(); });
self.addEventListener('activate', function (ev) { ev.waitUntil(self.clients.claim()); });

self.addEventListener('fetch', function (ev) {
  var pedido = ev.request, url = new URL(pedido.url);
  if (pedido.method !== 'GET' || url.origin !== self.location.origin) return;
  if (url.pathname.indexOf('/m/api/') === 0 || !ES_CARCASA.test(url.pathname)) return;   // la API va directa a la red
  // Primero la red (así una torre actualizada se ve al momento); la copia solo si no hay red.
  ev.respondWith(fetch(pedido).then(function (r) {
    if (r.ok) { var copia = r.clone(); caches.open(CARCASA).then(function (c) { c.put(url.pathname, copia); }); }
    return r;
  }, function () {
    return caches.open(CARCASA).then(function (c) { return c.match(url.pathname); }).then(function (r) { return r || Response.error(); });
  }));
});

function limpio(valor, respaldo) { return typeof valor === 'string' && valor.length > 0 && valor.length <= 120 ? valor : respaldo; }
function textos() {
  return caches.open(TEXTOS).then(function (c) { return c.match(LLAVE); })
    .then(function (r) { return r ? r.json() : {}; }).catch(function () { return {}; })
    .then(function (t) {
      return { titulo: limpio(t.titulo, 'Dixi Tower'), cuerpo: limpio(t.cuerpo, 'An agent needs you.'), idioma: /^[a-z]{2}$/.test(t.idioma || '') ? t.idioma : '' };
    });
}
// La página deja aquí el texto del aviso en su idioma.
self.addEventListener('message', function (ev) {
  var t = ev.data && ev.data.textos;
  if (!t || !ev.source || new URL(ev.source.url).origin !== self.location.origin) return;
  var guardado = JSON.stringify({ titulo: limpio(t.titulo, ''), cuerpo: limpio(t.cuerpo, ''), idioma: limpio(t.idioma, '') });
  ev.waitUntil(caches.open(TEXTOS).then(function (c) { return c.put(LLAVE, new Response(guardado, { headers: { 'Content-Type': 'application/json' } })); }));
});

self.addEventListener('push', function (ev) {
  ev.waitUntil(textos().then(function (t) {
    return self.registration.showNotification(t.titulo, { body: t.cuerpo, tag: 'dixi-tower', renotify: true, icon: '/m/icono-192.png', badge: '/m/icono-192.png' });
  }));
});

self.addEventListener('notificationclick', function (ev) {
  ev.notification.close();
  ev.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (ventanas) {
    for (var i = 0; i < ventanas.length; i++) {
      if (new URL(ventanas[i].url).pathname.indexOf('/m/') === 0 && 'focus' in ventanas[i]) return ventanas[i].focus();
    }
    return textos().then(function (t) { return self.clients.openWindow(t.idioma ? '/m/' + t.idioma + '/' : '/m/'); });
  }));
});
