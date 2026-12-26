import json
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]


def active_contract(doc):
    paths = list((ROOT / "contracts" / doc / "extracted").glob(f"{doc}_Contract_v*.json"))
    assert len(paths) == 1
    return json.loads(paths[0].read_text())


def test_no_expiry_exception_has_only_approved_records_and_fields():
    data = active_contract("DATA-1")
    profiles = {p["id"]: p for p in data["retention"]["profiles"]}
    assert profiles["p2_audit_evidence"]["expires_at_required"] is True

    expected = {
        "OrganizationAdmission": {"org_id", "admission_id", "admitted_at_utc", "lifecycle", "eligibility_version", "enrolled_at_utc", "updated_at_utc"},
        "Hold": {"org_id", "hold_id", "state", "set_at_utc", "released_at_utc", "set_request_id", "release_request_id", "reason_code", "set_actor_id", "release_actor_id"},
        "Marker": {"org_id", "audit_id", "execution_id", "cutoff_utc", "marked_at_utc", "system_actor_id"},
        "Hold proof": {"org_id", "hold_id", "operation", "request_id", "recorded_at_utc", "outcome", "actor_id", "reason_code"},
        "Replay / execution proof": {"org_id", "operation", "request_id", "hold_id", "execution_id", "schedule_occurrence_id", "cutoff_utc", "purge_count", "completed_at_utc", "result", "actor_id", "reason_code"},
    }
    exceptions = data["retention"]["tick128_no_expiry_exceptions"]
    assert {record["record_type"] for record in exceptions} == set(expected)
    assert len(exceptions) == len(expected)
    for record in exceptions:
        assert set(record["attributes"]) == expected[record["record_type"]]
        assert record["retention_profile"] == "p2_audit_evidence"
        assert record["expires_at_required"] is False
    assert all(set(record["data_classes"]) == expected[record["record_type"]] for record in exceptions)
    assert all(set(record["data_classes"].values()) <= {"c1", "c2"} for record in exceptions)


def test_exception_gate_rejects_unlisted_attributes_and_records():
    data = active_contract("DATA-1")
    gates = json.loads(next((ROOT / "contracts" / "DATA-1" / "extracted").glob("DATA-1_Test_Gates_v*.json")).read_text())
    gate = next(g for g in gates["gates"] if g["id"] == "DATA-1-TICK128-SCOPED-EXPIRY")
    assertion = next(a for a in gate["assertions"] if a["details"]["json_pointer"] == "/retention/tick128_no_expiry_exceptions")
    expected = assertion["details"]["equals"]
    assert data["retention"]["tick128_no_expiry_exceptions"] == expected
    altered = json.loads(json.dumps(expected))
    altered[0]["attributes"].append("unlisted")
    assert altered != expected
    altered = json.loads(json.dumps(expected))
    altered.append({"record_type": "unlisted"})
    assert altered != expected


def test_selector_exception_preserves_outbox_and_tenant_job_boundaries():
    dp = active_contract("DP-1")
    rule = next(rule for rule in dp["rules"] if rule.get("id") == "DP-002")
    assert "select_next_retention_org" in rule["statement"]
    assert "TEN-1-OUTBOX-REGISTRY-001" in rule["statement"]
    assert "No other tenant access or write is exempt" in rule["statement"]
    setup = next(rule for rule in dp["rules"] if rule.get("id") == "DP-003")
    assert "TEN-1-OUTBOX-REGISTRY-001" in setup["statement"]
    ten = active_contract("TEN-1")
    selector = ten["retention_organization_admission"]
    assert "No tenantless worker or generated scheduler" in selector["selector"]
    assert "one org, eligibility_version, grant revision and cycle" in selector["dispatch_receipt"]
    assert "only its matching committed execution proof establishes completion" in selector["dispatch_receipt"]


def test_retention_replay_and_hold_preserve_original_evidence():
    retention = active_contract("EVT-2")["primary_transition_audit_retention"]
    assert "never authorize disposal from the insertion snapshot" in retention["scope_and_representation"]
    assert "lowest UUID byte-order hold ID breaks ties" in retention["scope_and_representation"]
    assert "Original facts and insertion snapshots remain immutable and retained indefinitely" in retention["tombstone"]
    assert "No application read, physical deletion, restoration or EVT-1 event" in retention["tombstone"]
    assert "After current authorization succeeds" in retention["cutoff_replay_and_counts"]
    assert "even after receipt expiry" in retention["cutoff_replay_and_counts"]
    assert "live matching receipt and fresh authorization are required" in retention["cutoff_replay_and_counts"]


def test_ten_gate_targets_existing_per_org_protections():
    ten = active_contract("TEN-1")
    gates = json.loads(next((ROOT / "contracts" / "TEN-1" / "extracted").glob("TEN-1_Test_Gates_v*.json")).read_text())
    gate = next(g for g in gates["gates"] if g["id"] == "TEN-1-GATE-164")
    for assertion in gate["assertions"]:
        details = assertion["details"]
        value = ten
        for part in details["json_pointer"].strip("/").split("/"):
            value = value[int(part)] if isinstance(value, list) else value[part]
        assert value == details["equals"]
