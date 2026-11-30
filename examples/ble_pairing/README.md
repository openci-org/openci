# Flutter BLE pairing sample

Run the same Flutter app on two Android 12 or newer devices with Bluetooth enabled. On B, tap **Advertise**. On A, tap **Find and pair**. Grant Nearby devices access when asked and confirm Android's pairing prompt on the devices. The app displays Android's bond-state changes.

B publishes a fresh 16-byte value in a GATT characteristic that requires an encrypted link. After bonding, A reads the value. Compare **Encrypted value served** on B with **Encrypted value read** on A. Reopen both apps and tap **Check saved bonds** to query Android's stored bonds.

## Run the Patrol E2E

Pull requests that change this sample or its workflow run **Patrol Android BLE Pairing** on OpenCI Linux Large. To reproduce it, run the following command from this directory on a disposable Linux VM with nested KVM, Flutter 3.47.8 and the Android SDK.

```sh
bash tool/run_pairing.sh patrol
```

The runner builds the Patrol APKs, starts two fresh API 35 emulators on the same virtual radio, and grants Nearby devices access at installation. The peripheral test taps **Advertise** and stays online while the central test taps **Find and pair**. Patrol confirms the Android pairing prompt on both devices and opens the notification shade when Android delivers the request there.

The host compares the 16-byte values reported by the two apps, force-stops both apps, and runs the saved-bond test on each device. A passing run prints `PATROL_PAIRING_RESULT`. To drive the same scenario with ADB and UI Automator, run `bash tool/run_pairing.sh adb` and look for `PAIRING_RESULT`.
