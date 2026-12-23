# Prueba en Windows (WSL2) con AWS

**Español** · English below

## Propósito

Repetir la prueba de Dixi Tower en Windows sin tener una PC con Windows: una máquina Windows Server 2025 en AWS con virtualización anidada, que es lo que necesita WSL2.

## Pasos

1. `AWS_PROFILE=mi-perfil AWS_REGION=us-east-2 tests/windows/crear.sh`. Crea la máquina (`m8i.xlarge`, unos 0,40 USD por hora), con escritorio remoto y SSH abiertos solo para tu IP, espera la contraseña de `Administrator` y te dice cómo entrar.
2. SSH queda listo solo unos minutos después del arranque (el guion imprime cómo entrar). El escritorio remoto (en macOS, con Windows App) solo hace falta para ver el panel en Edge y los avisos.
3. Sigue la sección «En Windows (WSL2)» del [manual](../../docs/manual.es.md#en-windows-wsl2). En Windows Server, WSL se instala con el `.msi` de [sus versiones](https://github.com/microsoft/WSL/releases).
4. Comprueba: `dixi-tower doctor` reconoce WSL, `dixi-tower service install` deja el panel en `http://localhost:4310/` aunque cierres Ubuntu (con `curl.exe` desde Windows), un agente arranca, y al terminar su turno llega un aviso de Windows que abre el agente al hacer clic. Los avisos solo se ven si el panel se levantó desde tu sesión de escritorio remoto, no desde SSH. Desde SSH, el arranque al iniciar sesión se simula ejecutando con `Start-Process` la entrada «Dixi Tower» de `HKCU:\Software\Microsoft\Windows\CurrentVersion\Run` tras un `wsl --shutdown`.
5. `AWS_PROFILE=mi-perfil AWS_REGION=us-east-2 tests/windows/borrar.sh`. Borra la máquina, su disco, el grupo de seguridad y la llave.

La llave, la contraseña y los ids se guardan en `tests/windows/.estado/`, fuera de git, y se borran con `borrar.sh`.

## Instalador de Windows

La CI ya compila, instala, lanza (`-Paso`) y desinstala el instalador en cada PR (`tests/windows/instalador.ps1`), pero sin WSL: las máquinas de GitHub no lo tienen. En la máquina de AWS, desde el escritorio remoto:

1. Descarga `DixiTower-<versión>-setup.exe` de la release (o el artefacto `app-windows` del trabajo de la Release) y ábrelo. SmartScreen avisará porque aún no está firmado: «Más información» → «Ejecutar de todas formas».
2. Abre «Dixi Tower» desde el menú Inicio. Sin WSL debe abrir la consola de `instalar.ps1`; repítelo tras crear el usuario de Ubuntu hasta que el panel salga en una ventana propia de Edge.
3. Cierra la ventana, ejecuta `wsl --shutdown` y vuelve a abrir «Dixi Tower»: debe arrancar el servicio y mostrar el panel sin consola.
4. Desinstálalo en Configuración → Aplicaciones: desaparecen el acceso y la carpeta; lo de WSL sigue.

## Windows test (WSL2) on AWS

To repeat the Windows test without a Windows PC: `crear.sh` launches a Windows Server 2025 instance with nested virtualization (about USD 0.40/hour), open to your IP only; follow "On Windows (WSL2)" in the [manual](../../docs/manual.md#on-windows-wsl2); `borrar.sh` deletes everything. Both need `AWS_PROFILE` and `AWS_REGION`.

## Links

- [Manual](../../docs/manual.md)
- [Hoja de ruta](../../ROADMAP.md)
