(function () {
  var soportados = __IDIOMAS__;
  var preferidos = navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language];
  var destino = "__DEFECTO__";
  preferidos.some(function (idioma) {
    var codigo = String(idioma || "").toLowerCase().split("-")[0];
    if (soportados.indexOf(codigo) !== -1) { destino = codigo; return true; }
    return false;
  });
  location.replace("/" + destino + "/");
})();
