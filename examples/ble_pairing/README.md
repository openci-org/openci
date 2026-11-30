# Flutter BLE pairing sample

This Android app can advertise a GATT service or find and pair with the device advertising it. Both devices run the same Flutter app. The buttons call Android's Bluetooth APIs through a Flutter method channel.

## Run on two Android devices

Use two Bluetooth-enabled devices running Android 12 or newer. The advertising device must support BLE peripheral mode. From this directory, install dependencies and list the devices visible to Flutter.

```sh
flutter pub get
flutter devices
```

In separate terminals, run `flutter run -d DEVICE_ID` for each device, using its ID from `flutter devices`.

1. Grant Nearby devices access on both devices.
2. On device B, tap **Advertise**. On device A, tap **Find and pair**.
3. Confirm Android's pairing request on both devices. If Android delivers a notification, open it to reach the confirmation dialog.
4. Check that both apps display `BONDED`. B serves a random 16-byte value from a GATT characteristic that requires an encrypted link. The **Encrypted value read** on A should match **Encrypted value served** on B.
5. Close and reopen both apps, then tap **Check saved bonds** to see the peer stored by Android.
