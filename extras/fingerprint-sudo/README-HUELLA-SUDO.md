# Kit experimental: Lector de huellas Synaptics (`06CB:00BD`) para `sudo` en macOS

> **IMPORTANTE (leer antes de probar):**
> - Esto es **EXPERIMENTAL** (adaptado del port de `libfprint` a macOS de `JulioNectar`, cambiando el driver de `goodixmoc` al driver `synaptics` que soporta el sensor **Synaptics Prometheus `06CB:00BD`** del ThinkPad T14 Gen 2).
> - **SOLO sirve para autenticar `sudo` (u otros servicios PAM)** en la terminal. **NO** habilita Touch ID, desbloqueo de pantalla, inicio de sesión ni Apple Pay (esas funciones requieren el chip Secure Enclave de Apple).
> - No borra las huellas de Windows Hello almacenadas en el sensor.

## Paso 1: Reactivar el puerto USB `HS03` del sensor de huellas
En el EFI por defecto, `HS03` está excluido de `USBMap.kext` para ahorrar energía. Si quieres probar este kit:
1. Reemplaza `EFI/OC/Kexts/USBMap.kext` por `USBMap-with-FP.kext` (renombrándola a `USBMap.kext` — mantiene 14 puertos totales, dentro del límite de 15 de macOS).
2. Reinicia y comprueba que macOS ve el dispositivo USB `06cb:00bd`:
   ```zsh
   ioreg -p IOUSB -l | grep -i -E "Synaptics|06cb|00bd"
   ```

## Paso 2: Instalar dependencias y compilar en macOS
El driver `synaptics` de `libfprint` requiere `openssl@3` (puedes instalarlo con Homebrew: `brew install openssl@3 pkg-config meson ninja`):

```zsh
brew install openssl@3 pkg-config meson ninja
bash build-synaptics-fp.sh
```

## Paso 3: Probar sin instalar PAM todavía
```zsh
F=build/dist/xefp/xe-fp
$F list
$F enroll right-index
$F verify
```

## Paso 4: Activar en `sudo` (solo si `$F verify` funcionó bien)
```zsh
sudo bash install-pam.sh build/dist
sudo bash install-pam.sh build/dist --enable-sudo
```
Mantén esa terminal abierta y abre otra para probar `sudo -k; sudo -v`. Si algo falla o pasan 10 s, cae automáticamente a tu contraseña normal. Para desinstalar: `sudo bash uninstall-pam.sh`.
