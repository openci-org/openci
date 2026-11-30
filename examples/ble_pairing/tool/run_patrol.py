"""Schedule one Patrol runner on each AVD and compare the two app results."""

import concurrent.futures
import json
import re
import sys
import time

from verify_pairing import A, B, PACKAGE, adb, logs, prepare_device


def run_test(device, method):
    target = f"{PACKAGE}.PatrolGeneratedTests_pairing_test#test_{method}"
    runner = f"{PACKAGE}.test/pl.leancode.patrol.PatrolJUnitRunner"
    print(f"{device} starting Patrol {method}", flush=True)
    output = adb(device, "shell", "am", "instrument", "-w", "-e", "class",
                 target, runner, timeout=225)
    print(f"{device} {method}\n{output}", flush=True)
    if not re.search(r"^OK \(1 test\)$", output, re.MULTILINE):
        raise RuntimeError(f"{device}: Patrol {method} did not pass")


def evidence(device):
    return json.loads(adb(device, "exec-out", "run-as", PACKAGE, "cat",
                          "files/patrol-bond.json"))


def verify(app_apk, test_apk):
    for device in (A, B):
        prepare_device(device, app_apk)
        adb(device, "install", "-t", test_apk, timeout=120)

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        peripheral = pool.submit(run_test, B, "peripheral")
        deadline = time.monotonic() + 90
        while "Advertising pairing service" not in logs(B):
            if peripheral.done():
                peripheral.result()
                raise RuntimeError("Peripheral exited before advertising")
            if time.monotonic() >= deadline:
                raise RuntimeError("Peripheral did not start advertising")
            time.sleep(0.5)
        run_test(A, "central")
        adb(B, "shell", "run-as", PACKAGE, "touch", "files/central-read")
        peripheral.result()

        central_result, peripheral_result = evidence(A), evidence(B)
        value = central_result["value"]
        if not re.fullmatch("[0-9a-f]{32}", value) or value != peripheral_result["value"]:
            raise RuntimeError("The two apps did not report the same 16-byte GATT value")
        for device in (A, B):
            print(f"{device}\n{logs(device)}", flush=True)
            adb(device, "shell", "am", "force-stop", PACKAGE)
        restarted = [pool.submit(run_test, device, "saved_bond") for device in (A, B)]
        for test in restarted:
            test.result()

    print("PATROL_PAIRING_RESULT " + json.dumps({
        "central": central_result, "peripheral": peripheral_result,
        "persisted_after_app_restart": True,
    }, sort_keys=True), flush=True)


if __name__ == "__main__":
    try:
        verify(*sys.argv[1:])
    except Exception:
        for serial in (A, B):
            print(f"{serial}\n{logs(serial)}", flush=True)
            lines = adb(serial, "logcat", "-d", "-v", "brief", "-s",
                        "flutter:I", "AndroidRuntime:E", "*:S").splitlines()
            print("\n".join(lines[-65:]), flush=True)
        raise
