package org.openci.ble_pairing_sample

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.SecureRandom
import java.util.UUID

@SuppressLint("MissingPermission") // All Bluetooth actions start after the runtime permission check.
class MainActivity : FlutterActivity() {
    private val serviceId = UUID.fromString("7ce62ddd-6470-49b0-a784-420425e63658")
    private val valueId = UUID.fromString("7ce62dde-6470-49b0-a784-420425e63658")
    private val permissions = arrayOf(Manifest.permission.BLUETOOTH_SCAN,
        Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT)
    private val manager by lazy { getSystemService(BluetoothManager::class.java) }
    private val adapter get() = manager.adapter
    private lateinit var channel: MethodChannel
    private var pendingAction: String? = null
    private var server: BluetoothGattServer? = null
    private var client: BluetoothGatt? = null
    private var scanning = false
    private var advertising = false
    private var connectedPeer: BluetoothDevice? = null
    private var value = byteArrayOf()

    private fun report(message: String) {
        Log.i("BlePairSample", message)
        runOnUiThread { if (!isDestroyed) channel.invokeMethod("event", message) }
    }

    private fun stateName(state: Int) = when (state) {
        BluetoothDevice.BOND_NONE -> "NONE"
        BluetoothDevice.BOND_BONDING -> "BONDING"
        BluetoothDevice.BOND_BONDED -> "BONDED"
        else -> "UNKNOWN"
    }

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    private val bonds = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            @Suppress("DEPRECATION")
            val device = intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE) ?: return
            if (device != connectedPeer) return
            val prior = intent.getIntExtra(BluetoothDevice.EXTRA_PREVIOUS_BOND_STATE, -1)
            val state = intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1)
            report("Bond ${device.address}: ${stateName(prior)} -> ${stateName(state)}")
            if (state == BluetoothDevice.BOND_BONDED) {
                showSavedBonds()
                client?.let { discover(it) }
            }
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "org.openci.ble_pairing_sample/ble")
        val filter = IntentFilter(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(bonds, filter, Context.RECEIVER_EXPORTED)
        else @Suppress("DEPRECATION") registerReceiver(bonds, filter)
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("advertise", "pair", "bonds")) {
                result.notImplemented()
            } else {
                if (permissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
                    perform(call.method)
                } else if (pendingAction == null) {
                    pendingAction = call.method
                    requestPermissions(permissions, 101)
                }
                result.success(null)
            }
        }
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, names, grants)
        if (code != 101) return
        val action = pendingAction ?: return
        pendingAction = null
        if (permissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) perform(action)
        else report("Nearby devices permission is required.")
    }

    private fun perform(action: String) {
        if (adapter?.isEnabled != true) { report("Turn on Bluetooth."); return }
        if (action == "bonds") return showSavedBonds()
        stopRadio()
        if (action == "advertise") startServer() else startScan()
    }

    private fun showSavedBonds() {
        val peers = adapter.bondedDevices.sortedBy { it.address }
        report("Saved bonds (${peers.size}): " + peers.joinToString { "${it.address} ${stateName(it.bondState)}" })
    }

    private fun startServer() {
        value = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val service = BluetoothGattService(serviceId, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        service.addCharacteristic(BluetoothGattCharacteristic(valueId,
            BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ_ENCRYPTED))
        server = manager.openGattServer(this, serverEvents)
        if (server?.addService(service) != true) report("Could not publish GATT service.")
    }

    private val serverEvents = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService) = runOnUiThread {
            if (status != BluetoothGatt.GATT_SUCCESS) { report("Service error: $status"); return@runOnUiThread }
            val advertiser = adapter.bluetoothLeAdvertiser
            if (advertiser == null) { report("BLE advertising unavailable."); return@runOnUiThread }
            val settings = AdvertiseSettings.Builder().setConnectable(true)
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).build()
            val data = AdvertiseData.Builder().addServiceUuid(ParcelUuid(serviceId)).build()
            advertising = true
            advertiser.startAdvertising(settings, data, advertiseEvents)
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) = runOnUiThread {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                connectedPeer = device
                report("Peripheral connected: ${device.address}")
            }
        }

        override fun onCharacteristicReadRequest(device: BluetoothDevice, id: Int, offset: Int,
                                                 characteristic: BluetoothGattCharacteristic) {
            val success = characteristic.uuid == valueId && offset in 0..value.size
            server?.sendResponse(device, id, if (success) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE,
                offset, if (success) value.copyOfRange(offset, value.size) else byteArrayOf())
            if (success) report("Encrypted value served: ${hex(value)}")
        }
    }

    private val advertiseEvents = object : AdvertiseCallback() {
        override fun onStartSuccess(settings: AdvertiseSettings) = report("Advertising pairing service")
        override fun onStartFailure(error: Int) = report("Advertising failed: $error")
    }

    private fun startScan() {
        val filter = ScanFilter.Builder().setServiceUuid(ParcelUuid(serviceId)).build()
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        scanning = true
        adapter.bluetoothLeScanner.startScan(listOf(filter), settings, scanEvents)
        report("Scanning for pairing service")
    }

    private val scanEvents = object : ScanCallback() {
        override fun onScanResult(type: Int, result: ScanResult) = runOnUiThread {
            if (!scanning) return@runOnUiThread
            stopScan()
            val device = result.device
            connectedPeer = device
            report("Found peripheral: ${device.address}")
            client = device.connectGatt(this@MainActivity, false, clientEvents, BluetoothDevice.TRANSPORT_LE)
        }
        override fun onScanFailed(error: Int) = report("Scan failed: $error")
    }

    private fun discover(gatt: BluetoothGatt) {
        if (!gatt.discoverServices()) report("Service discovery did not start.")
    }

    private val clientEvents = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, state: Int) = runOnUiThread {
            if (gatt !== client) return@runOnUiThread
            if (status != BluetoothGatt.GATT_SUCCESS || state != BluetoothProfile.STATE_CONNECTED) {
                report("GATT disconnected: $status"); return@runOnUiThread
            }
            val device = gatt.device
            report("LE connected: ${device.address}, bond ${stateName(device.bondState)}")
            when (device.bondState) {
                BluetoothDevice.BOND_NONE -> if (!device.createBond()) report("Pairing request rejected.")
                BluetoothDevice.BOND_BONDED -> discover(gatt)
            }
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            val characteristic = gatt.getService(serviceId)?.getCharacteristic(valueId)
            if (status != BluetoothGatt.GATT_SUCCESS || characteristic == null || !gatt.readCharacteristic(characteristic))
                report("Could not read encrypted characteristic: $status")
        }

        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic,
                                          bytes: ByteArray, status: Int) = readResult(bytes, status)

        @Suppress("DEPRECATION")
        @Deprecated("Android 12 callback")
        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic,
                                          status: Int) = readResult(characteristic.value ?: byteArrayOf(), status)
    }

    private fun readResult(bytes: ByteArray, status: Int) {
        if (status == BluetoothGatt.GATT_SUCCESS) report("Encrypted value read: ${hex(bytes)}")
        else report("Encrypted read failed: $status")
    }

    private fun stopScan() {
        if (scanning) adapter.bluetoothLeScanner?.stopScan(scanEvents)
        scanning = false
    }

    private fun stopRadio() {
        stopScan()
        if (advertising) adapter.bluetoothLeAdvertiser?.stopAdvertising(advertiseEvents)
        advertising = false
        client?.close()
        client = null
        server?.close()
        server = null
        connectedPeer = null
    }

    override fun onDestroy() {
        if (permissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) stopRadio()
        unregisterReceiver(bonds)
        super.onDestroy()
    }
}
