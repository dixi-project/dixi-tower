// Página móvil de Dixi Tower. Habla solo con la API de la puerta (/m/api/v1/) y pinta siempre
// con textContent: lo que llega de la consola o de GitHub nunca se interpreta como HTML.
// La credencial vive en una cookie HttpOnly que este código no puede leer ni guarda en otro sitio.
(function () {
  'use strict';
  var API = '/m/api/v1/';
  var T = JSON.parse(document.body.dataset.textos);
  var PANTALLAS = ['ligar', 'agentes', 'consola', 'pr'];
  var actual = null, agente = null, marca = '', corte = null, reloj = null, vivo = true, urgentes = null, avisosVistos = false;
  function $(id) { return document.getElementById(id); }
  function t(clave, valores) {
    var s = T[clave] || clave;
    Object.keys(valores || {}).forEach(function (k) { s = s.replace('{' + k + '}', valores[k]); });
    return s;
  }
  function aviso(texto) { $('aviso').textContent = texto || ''; $('aviso').hidden = !texto; }
  // Un solo sitio para el aviso de red: aparece al fallar y se quita solo cuando la torre vuelve a responder.
  function red(bien) {
    $('red').hidden = true;
    if (!bien) aviso(T.e_red); else if ($('aviso').textContent === T.e_red) aviso('');
  }
  function mostrar(nombre) {
    PANTALLAS.forEach(function (p) { $('pantalla-' + p).hidden = p !== nombre; });
    $('atras').hidden = nombre !== 'consola' && nombre !== 'pr';
    actual = nombre;
    if (nombre !== 'consola' && nombre !== 'pr') { soltarConsola(); agente = null; }
    clearInterval(reloj);
    if (nombre === 'agentes') { cargarAgentes(); reloj = setInterval(cargarAgentes, 5000); if (!avisosVistos) { avisosVistos = true; cargarAvisos(); } }
    window.scrollTo(0, 0);
  }
  function pedir(ruta, opciones) {
    opciones = opciones || {};
    var cab = {}, cuerpo;
    if (opciones.cuerpo !== undefined) { cab['Content-Type'] = 'application/json'; cuerpo = JSON.stringify(opciones.cuerpo); }
    return fetch(API + ruta, { method: opciones.metodo || 'GET', headers: cab, body: cuerpo, credentials: 'same-origin', cache: 'no-store', signal: opciones.signal })
      .then(function (r) {
        red(true);
        if (r.status === 304) return { estado: 304, datos: null };
        return r.json().catch(function () { return {}; }).then(function (d) { return { estado: r.status, datos: d }; });
      }, function (ex) {
        if (!ex || ex.name !== 'AbortError') red(false);
        throw ex;
      });
  }
  // Devuelve true si la respuesta fue un error (y ya lo mostró). Sin credencial: vuelve a ligar.
  function fallo(res) {
    if (res.estado < 400) return false;
    var clave = res.datos && res.datos.error;
    if (res.estado === 401) { mostrar('ligar'); aviso(T.e_sin_credencial); return true; }
    aviso(T['e_' + clave] || T.e_generico);
    return true;
  }
  function sinRed() { aviso(T.e_red); }

  // ── Ligar: el código llega en el fragmento del enlace del QR, o lo escribe la persona
  function nombreDeEsteCelular() {
    var ua = navigator.userAgent || '';
    return /iPad/.test(ua) ? 'iPad' : /iPhone/.test(ua) ? 'iPhone' : /Android/.test(ua) ? 'Android' : T.dispositivo;
  }
  function ligar(codigo, nombre) {
    $('ligar').disabled = true; $('ligar').textContent = T.ligando; aviso('');
    return pedir('emparejar', { metodo: 'POST', cuerpo: { codigo: codigo, nombre: nombre || nombreDeEsteCelular() } })
      .then(function (res) {
        if (res.estado === 200) { $('codigo').value = ''; mostrar('agentes'); return; }
        mostrar('ligar');
        aviso(T['e_' + (res.datos && res.datos.error)] || T.e_generico);
      }, function () { mostrar('ligar'); sinRed(); })
      .then(function () { $('ligar').disabled = false; $('ligar').textContent = T.ligar_boton; });
  }
  $('form-ligar').addEventListener('submit', function (ev) {
    ev.preventDefault();
    var codigo = $('codigo').value.trim();
    if (codigo) ligar(codigo, $('nombre').value.trim());
  });

  // ── Agentes: primero los que te necesitan
  function cargarAgentes() {
    if (document.hidden) return;
    pedir('agentes').then(function (res) {
      if (actual !== 'agentes' || fallo(res)) return;
      aviso('');
      var lista = (res.datos.agentes || []).slice().sort(function (a, b) {
        return (b.te_necesita ? 1 : 0) - (a.te_necesita ? 1 : 0) || (b.viva ? 1 : 0) - (a.viva ? 1 : 0);
      });
      var ul = $('agentes');
      ul.textContent = '';
      lista.forEach(function (a) {
        var li = document.createElement('li'), b = document.createElement('button');
        var n = document.createElement('span'), e = document.createElement('span'), s = document.createElement('span');
        b.type = 'button'; b.className = 'agente' + (a.te_necesita ? ' urge' : '') + (a.viva ? '' : ' apagado');
        b.dataset.agente = a.agente;
        n.className = 'n'; n.textContent = a.apodo || a.agente;
        e.className = 'estado'; e.textContent = T['e_' + a.estado] || a.estado || '';
        s.className = 's'; s.textContent = a.titulo || a.rama || '';
        b.appendChild(n); b.appendChild(e); b.appendChild(s); li.appendChild(b); ul.appendChild(li);
      });
      $('sin-agentes').hidden = lista.length > 0;
      var cuantos = res.datos.te_necesita || 0;
      $('urgen').textContent = cuantos ? t('te_necesitan', { n: cuantos }) : '';
      $('urgen').hidden = !cuantos;
      // Con la app abierta: vibra cuando un agente que no te necesitaba pasa a necesitarte.
      var ahora = {}, nuevo = false;
      lista.forEach(function (a) { if (a.te_necesita) { ahora[a.agente] = 1; if (urgentes && !urgentes[a.agente]) nuevo = true; } });
      urgentes = ahora;
      if (nuevo && navigator.vibrate) navigator.vibrate(200);
    }, function () { if (actual === 'agentes') sinRed(); });
  }
  $('agentes').addEventListener('click', function (ev) {
    var b = ev.target.closest('[data-agente]');
    if (b) abrirAgente(b.dataset.agente);
  });

  // ── Consola: sondeo largo; la torre responde en cuanto cambia el texto
  function soltarConsola() { if (corte) { corte.abort(); corte = null; } }
  function pintarEstado(viva) {
    vivo = viva;
    $('cerrada').hidden = viva; $('reanudar').hidden = viva; $('detener').hidden = !viva;
    $('caja').disabled = $('enviar').disabled = !viva;
    [].forEach.call($('teclas').children, function (b) { b.disabled = !viva; });
  }
  function abrirAgente(nombre) {
    agente = nombre; marca = '';
    $('agente-nombre').textContent = nombre; $('agente-estado').textContent = ''; $('agente-rama').textContent = '';
    $('consola').textContent = ''; pintarEstado(true); aviso('');
    mostrar('consola');
    pedir('agentes/' + encodeURIComponent(nombre)).then(function (res) {
      if (agente !== nombre || fallo(res)) return;
      var a = res.datos.agente || {};
      $('agente-nombre').textContent = a.apodo || nombre;
      $('agente-estado').textContent = T['e_' + a.estado] || a.estado || '';
      if (a.rama) $('agente-rama').textContent = t('rama', { rama: a.rama, commits: a.commits || 0, sucios: a.sin_commit || 0 });
    }, function () {});
    seguirConsola(nombre);
  }
  function seguirConsola(nombre) {
    if (agente !== nombre || actual !== 'consola') return;
    soltarConsola();
    corte = new AbortController();
    var consulta = marca ? '?desde=' + encodeURIComponent(marca) + '&espera=25' : '';
    pedir('agentes/' + encodeURIComponent(nombre) + '/consola' + consulta, { signal: corte.signal }).then(function (res) {
      if (agente !== nombre) return;
      if (res.estado === 200) {
        var pre = $('consola'), abajo = pre.scrollHeight - pre.scrollTop - pre.clientHeight < 40;
        pre.textContent = res.datos.texto || '';
        if (abajo || !marca) pre.scrollTop = pre.scrollHeight;
        marca = res.datos.marca || '';
        pintarEstado(res.datos.viva !== false);
      } else if (res.estado !== 304 && fallo(res)) {
        return;
      }
      setTimeout(function () { seguirConsola(nombre); }, vivo ? 200 : 4000);
    }, function (ex) {
      if (ex && ex.name === 'AbortError') return;
      setTimeout(function () { seguirConsola(nombre); }, 3000);
    });
  }
  function orden(parte, cuerpo) {
    var nombre = agente;
    return pedir('agentes/' + encodeURIComponent(nombre) + '/' + parte, { metodo: 'POST', cuerpo: cuerpo || {} })
      .then(function (res) { if (!fallo(res)) { aviso(''); return true; } return false; }, function () { sinRed(); return false; });
  }
  $('form-caja').addEventListener('submit', function (ev) {
    ev.preventDefault();
    var texto = $('caja').value;
    if (!texto.trim() || !agente) return;
    $('enviar').disabled = true;
    orden('texto', { texto: texto }).then(function (bien) { if (bien) $('caja').value = ''; $('enviar').disabled = !vivo; });
  });
  $('teclas').addEventListener('click', function (ev) {
    var b = ev.target.closest('[data-tecla]');
    if (b && agente) orden('tecla', { tecla: b.dataset.tecla });
  });
  // Detener pide un segundo toque: en el celular un toque suelto se escapa fácil.
  var armado = null;
  $('detener').addEventListener('click', function () {
    var b = $('detener');
    if (!armado) {
      b.textContent = T.detener_confirma;
      armado = setTimeout(function () { armado = null; b.textContent = T.detener; }, 3000);
      return;
    }
    clearTimeout(armado); armado = null; b.textContent = T.detener;
    orden('detener');
  });
  $('reanudar').addEventListener('click', function () { orden('reanudar'); });

  // ── PR de la rama: solo lectura
  $('ver-pr').addEventListener('click', function () {
    var nombre = agente;
    $('pr-numero').textContent = ''; $('pr-nombre').textContent = ''; $('pr-checks').textContent = '';
    $('pr-vacio').hidden = true; $('pr-conflictos').hidden = true;
    mostrar('pr'); agente = nombre;
    pedir('agentes/' + encodeURIComponent(nombre) + '/pr').then(function (res) {
      if (agente !== nombre || actual !== 'pr' || fallo(res)) return;
      var pr = res.datos.pr;
      $('pr-vacio').hidden = !!pr;
      if (!pr) return;
      $('pr-numero').textContent = t('pr_numero', { n: pr.numero, estado: pr.estado || '' });
      $('pr-nombre').textContent = pr.titulo || '';
      $('pr-conflictos').hidden = !pr.conflictos;
      var ul = $('pr-checks'), checks = pr.checks || [];
      checks.forEach(function (c) {
        var li = document.createElement('li'), e = document.createElement('span');
        li.className = 'chk ' + (/^[a-z]+$/.test(c.estado || '') ? c.estado : 'neutro');
        e.className = 'estado'; e.textContent = T['chk_' + c.estado] || c.estado || '';
        li.appendChild(document.createTextNode(c.nombre || '?')); li.appendChild(e); ul.appendChild(li);
      });
      if (!checks.length) { var li = document.createElement('li'); li.className = 'tenue'; li.textContent = T.pr_sin_checks; ul.appendChild(li); }
    }, function () { sinRed(); });
  });
  $('atras').addEventListener('click', function () {
    if (actual === 'pr' && agente) { var nombre = agente; mostrar('consola'); agente = nombre; marca = ''; seguirConsola(nombre); }
    else mostrar('agentes');
  });
  document.addEventListener('visibilitychange', function () {
    if (document.hidden) { soltarConsola(); return; }
    if (actual === 'agentes') cargarAgentes();
    if (actual === 'consola' && agente) seguirConsola(agente);
  });

  // ── App instalable y avisos con la app cerrada (Web Push). El aviso llega vacío: el texto lo pone
  // el service worker, que lo recibe de aquí en el idioma de la página.
  var registro = null;
  if ('serviceWorker' in navigator) {
    registro = navigator.serviceWorker.register('/m/sw.js', { scope: '/m/' }).then(function () { return navigator.serviceWorker.ready; });
    registro.then(function (reg) {
      if (reg.active) reg.active.postMessage({ textos: { titulo: T.aviso_titulo, cuerpo: T.aviso_cuerpo, idioma: document.documentElement.lang } });
    }, function () {});
  }
  function bytes(b64) {
    var crudo = atob(b64.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((b64.length + 3) % 4)), res = new Uint8Array(crudo.length);
    for (var i = 0; i < crudo.length; i++) res[i] = crudo.charCodeAt(i);
    return res;
  }
  function pintarAvisos(estado, texto) {
    // estado: 'no' (no se puede), 'apagado' o 'activo'
    $('caja-avisos').hidden = false;
    $('avisos-estado').textContent = texto || (estado === 'activo' ? T.avisos_activos : '');
    $('avisos').hidden = estado === 'no';
    $('avisos').disabled = false;
    $('avisos').textContent = estado === 'activo' ? T.avisos_quitar : T.avisos_activar;
    $('avisos').dataset.estado = estado;
    $('avisos-probar').hidden = estado !== 'activo';
  }
  function cargarAvisos() {
    if (!registro || !('PushManager' in window) || !('Notification' in window)) {
      var enIphone = /iPhone|iPad/.test(navigator.userAgent || '') && !window.navigator.standalone;
      return pintarAvisos('no', enIphone ? T.avisos_instalar : T.avisos_no_disponibles);
    }
    pedir('avisos').then(function (res) {
      if (res.estado !== 200) return;
      if (!res.datos.disponible) return pintarAvisos('no', T.e_avisos_sin_openssl);
      if (Notification.permission === 'denied') return pintarAvisos('no', T.avisos_denegados);
      return registro.then(function (reg) { return reg.pushManager.getSubscription(); }).then(function (sus) {
        if (!sus) return pintarAvisos('apagado');
        if (res.datos.suscrito) return pintarAvisos('activo');
        // El navegador sigue suscrito pero la torre lo olvidó (por ejemplo, se volvió a ligar): se repone.
        return pedir('avisos/suscribir', { metodo: 'POST', cuerpo: { endpoint: sus.endpoint } })
          .then(function (r2) { pintarAvisos(r2.estado === 200 ? 'activo' : 'apagado'); });
      });
    }).catch(function () {});
  }
  function suscribir(reg, clave) {
    var opciones = { userVisibleOnly: true, applicationServerKey: bytes(clave) };
    return reg.pushManager.subscribe(opciones).catch(function () {
      // Queda una suscripción hecha con la clave de otra torre: se suelta y se pide de nuevo.
      return reg.pushManager.getSubscription().then(function (vieja) { return vieja ? vieja.unsubscribe() : null; })
        .then(function () { return reg.pushManager.subscribe(opciones); });
    });
  }
  function activarAvisos() {
    return Notification.requestPermission().then(function (permiso) {
      if (permiso !== 'granted') return pintarAvisos(permiso === 'denied' ? 'no' : 'apagado', permiso === 'denied' ? T.avisos_denegados : '');
      return pedir('avisos').then(function (res) {
        if (fallo(res)) return pintarAvisos('apagado');
        if (!res.datos.disponible) return pintarAvisos('no', T.e_avisos_sin_openssl);
        return registro.then(function (reg) { return suscribir(reg, res.datos.clave); }).then(function (sus) {
          return pedir('avisos/suscribir', { metodo: 'POST', cuerpo: { endpoint: sus.endpoint } });
        }).then(function (r2) { if (fallo(r2)) return pintarAvisos('apagado'); aviso(''); pintarAvisos('activo'); });
      });
    });
  }
  function quitarAvisos() {
    return registro.then(function (reg) { return reg.pushManager.getSubscription(); })
      .then(function (sus) { return sus ? sus.unsubscribe() : null; })
      .then(function () { return pedir('avisos/quitar', { metodo: 'POST', cuerpo: {} }); })
      .then(function (res) { if (!fallo(res)) pintarAvisos('apagado'); });
  }
  $('avisos').addEventListener('click', function () {
    var b = $('avisos');
    b.disabled = true;
    (b.dataset.estado === 'activo' ? quitarAvisos() : activarAvisos())
      .catch(function () { aviso(T.e_generico); }).then(function () { b.disabled = false; });
  });
  $('avisos-probar').addEventListener('click', function () {
    pedir('avisos/probar', { metodo: 'POST', cuerpo: {} }).then(function (res) { if (!fallo(res)) aviso(T.avisos_prueba_enviada); }, function () { sinRed(); });
  });

  // ── Arranque: si el enlace trae el código, se canjea y se borra de la barra de direcciones
  var m = /[#&]c=([\w-]{16,64})/.exec(location.hash || '');
  if (m) {
    history.replaceState(null, '', location.pathname);
    ligar(m[1], '');
  } else {
    pedir('sesion').then(function (res) {
      if (res.estado === 200) mostrar('agentes'); else { mostrar('ligar'); if (res.estado !== 401) fallo(res); }
    }, function () { mostrar('ligar'); sinRed(); });
  }
})();
