# Dylib Injector (runtime)

`Tweaks > Apps > Dylib Injector` loads a `.dylib` into an already installed app
without re-signing it.

## Requirements

1. Run the exploit (`Run Exploit`).
2. Run the sandbox escape (`Initialize System` / `Escape Sandbox`).
3. The target app must be a sideloaded app that accepts unsigned dylibs (the
   usual `get-task-allow` / library-validation setup used by signing tools).
   App Store apps may reject the dylib with `dlopen returned NULL`.

## Steps

1. Put `.dylib` files into lara-f2's Documents folder (`Files > On My iPhone >
   lara-f2`, or `Documents/` by other means). Subfolders are scanned too.
2. Open `Tweaks > Apps > Dylib Injector`, tap `Reload Dylibs & Apps`.
3. Select the dylib and the target app.
4. Tap `Inject & Open App`.

lara-f2 launches the target, waits for its process, attaches RemoteCall to it
and calls `dlopen(path, RTLD_NOW)` inside the target. lara-f2 is brought back
to the front afterwards.

The dylib is copied to
`<target data container>/Documents/LaraInject/<name>.dylib` first so the
target app's own sandbox can read it.

## Limits

- Runtime only: the injection lasts until the target process is terminated.
  After the target is killed or the device reboots, inject again.
- While injecting, the app keeps the kernel carrier alive across the brief
  background transition and plays the silent keepalive audio. If lara-f2 is
  force-quit in that window, reboot before a new session.
- The dylib must be built for arm64/arm64e iOS and must not require an older
  or newer iOS than the target.

## Logs

Messages are prefixed with `(inject)` in the lara log.
