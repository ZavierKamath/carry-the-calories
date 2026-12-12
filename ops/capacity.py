"""Claim one Always Free VM in the preconfigured Carry compartment, then stop."""

import fcntl
import json
import subprocess
import time
import uuid
from pathlib import Path

import oci

ROOT = Path.home() / ".local/state/carry-oci"
KEY = ["service", "carry-calories", "account", "oci-launcher"]
TIMER = "carry-capacity.timer"


def eligible(plans, cores, memory, storage):
    return plans == ["FREE_TRIAL"] and cores >= 1 and memory >= 2 and storage >= 50


def launch(compute, cfg, root):
    model = oci.core.models
    pending = root / "pending.json"
    done = root / "instance"
    if done.exists():
        return done.read_text()
    # A lost response may mean a successful launch. Replay only that request,
    # and stop before Oracle's 24-hour idempotency window expires.
    if pending.exists():
        if time.time() - pending.stat().st_mtime > 18 * 3600:
            raise RuntimeError("Unresolved launch. Check OCI before retrying.")
        ads = [json.loads(pending.read_text())["domain"]]
    else:
        ads = cfg["ads"]
    for ad in ads:
        spec = model.LaunchInstanceDetails(
            compartment_id=cfg["compartment"],
            availability_domain=ad,
            display_name="carry-backend",
            shape="VM.Standard.A1.Flex",
            shape_config=model.LaunchInstanceShapeConfigDetails(
                ocpus=1, memory_in_gbs=2
            ),
            source_details=model.InstanceSourceViaImageDetails(
                image_id=cfg["image"],
                boot_volume_size_in_gbs=50,
                boot_volume_vpus_per_gb=10,
            ),
            create_vnic_details=model.CreateVnicDetails(
                subnet_id=cfg["subnet"], assign_public_ip=True, hostname_label="carry"
            ),
            metadata={
                "ssh_authorized_keys": (root / "carry_key.pub").read_text().strip()
            },
        )
        if not pending.exists():
            pending.write_text(json.dumps({"domain": ad, "token": uuid.uuid4().hex}))
        token = json.loads(pending.read_text())["token"]
        try:
            vm = compute.launch_instance(spec, opc_retry_token=token).data
        except oci.exceptions.ServiceError as e:
            if "out of host capacity" not in e.message.lower():
                raise
            print(ad.split(":")[-1], "out of capacity")
            pending.unlink()
            continue
        done.write_text(vm.id)
        pending.unlink()
        return vm.id
    return None


def stop(message):
    print(message)
    subprocess.run(["systemctl", "--user", "disable", "--now", TIMER], check=True)
    subprocess.run(
        ["notify-send", "-u", "critical", "Carry · Oracle Cloud", message], check=False
    )


def main():
    if (ROOT / "instance").exists():
        stop("A VM was already claimed. No further attempts.")
        return
    cfg = json.loads((ROOT / "settings.json").read_text())
    if cfg["region"] != "us-chicago-1":
        stop("Unexpected region. No VM requested.")
        return
    auth = {k: cfg[k] for k in ("user", "fingerprint", "tenancy", "region")}
    auth["key_content"] = subprocess.check_output(
        ["secret-tool", "lookup", *KEY], text=True, timeout=10
    )

    def client(cls):
        return cls(auth, retry_strategy=oci.retry.NoneRetryStrategy(), timeout=(8, 25))

    compute = client(oci.core.ComputeClient)
    instances = oci.pagination.list_call_get_all_results(
        compute.list_instances, cfg["compartment"]
    ).data
    active = [vm for vm in instances if vm.lifecycle_state != "TERMINATED"]
    if active:
        if len(active) == 1 and active[0].display_name == "carry-backend":
            (ROOT / "instance").write_text(active[0].id)
        stop("Instance found in Carry. Stopped to prevent duplicates.")
        return
    tenant = cfg["tenancy"]
    billing = client(oci.tenant_manager_control_plane.SubscriptionClient)
    plans = [
        plan.payment_model
        for plan in billing.list_subscriptions(compartment_id=tenant).data.items
    ]
    limits = client(oci.limits.LimitsClient)

    def available(service, name):
        return (
            limits.get_resource_availability(service, name, tenant).data.available or 0
        )

    if not eligible(
        plans,
        available("compute", "standard-a1-core-regional-count"),
        available("compute", "standard-a1-memory-regional-count"),
        available("block-storage", "total-free-storage-gb-regional"),
    ):
        stop("Cannot verify unused Always Free allowance. No VM requested.")
        return
    if launch(compute, cfg, ROOT):
        stop(
            "Oracle accepted the free VM launch. Carry is still on the laptop until deployment."
        )


if __name__ == "__main__":
    with (ROOT / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            main()
        except oci.exceptions.ServiceError as e:
            print(e.operation_name, e.status, e.code)
            if e.status in (400, 401, 403, 404):
                stop(
                    "Oracle could not authorize or validate a request. Check carry-capacity.service."
                )
            raise SystemExit(1)
        except RuntimeError as e:
            stop(str(e))
            raise SystemExit(1)
