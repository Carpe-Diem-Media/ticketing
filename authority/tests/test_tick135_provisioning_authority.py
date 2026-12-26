import copy
import json
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
DOCS = ("TEN-1", "IAM-1", "DATA-1", "EVT-2")


def artifacts(doc):
    directory = ROOT / "contracts" / doc / "extracted"
    contract, = directory.glob(f"{doc}_Contract_v*.json")
    gates, = directory.glob(f"{doc}_Test_Gates_v*.json")
    return json.loads(contract.read_text()), json.loads(gates.read_text())


def pointer(document, path):
    value = document
    for encoded in path.lstrip("/").split("/"):
        part = encoded.replace("~1", "/").replace("~0", "~")
        value = value[int(part)] if isinstance(value, list) else value[part]
    return value


def assertions(gates):
    for gate in gates["gates"]:
        for assertion in gate.get("assertions", []):
            details = assertion.get("details", {})
            if (assertion.get("mode") == "automated" and assertion.get("type") == "json_pointer_equals"
                    and details.get("artifact_kind") == "contract"):
                yield gate["id"], details


@pytest.mark.parametrize("doc", DOCS)
def test_all_contract_pointer_assertions_match_selected_body(doc):
    contract, gates = artifacts(doc)
    checks = list(assertions(gates))
    assert checks
    for gate_id, details in checks:
        expected = details.get("equals", details.get("expected"))
        assert pointer(contract, details["json_pointer"]) == expected, (doc, gate_id, details["json_pointer"])


@pytest.mark.parametrize("doc,field", [
    ("TEN-1", "retention_organization_admission"),
    ("IAM-1", "platform_provisioning_authorization"),
    ("DATA-1", "retention"),
    ("EVT-2", "primary_transition_audit_retention"),
])
def test_reconciliation_gate_detects_a_changed_protected_section(doc, field):
    contract, gates = artifacts(doc)
    checks = [details for gate_id, details in assertions(gates) if gate_id == f"{doc}-TICK135-RECONCILIATION"]
    assert checks
    altered = copy.deepcopy(contract)
    altered[field] = {}
    relevant = [details for details in checks
                if details["json_pointer"] == f"/{field}" or details["json_pointer"].startswith(f"/{field}/")]
    assert relevant
    assert any(not _pointer_exists(altered, details["json_pointer"])
               or pointer(altered, details["json_pointer"]) != details["equals"] for details in relevant)


def _pointer_exists(document, path):
    try:
        pointer(document, path)
    except (KeyError, IndexError, ValueError, TypeError):
        return False
    return True


def test_approval_hold_audit_preserves_inherited_context_and_owner_scope():
    ten, _ = artifacts("TEN-1")
    iam, _ = artifacts("IAM-1")
    data, _ = artifacts("DATA-1")
    hold = ten["retention_organization_admission"]["approval_evidence_hold"]
    for term in ("org_id", "actor_id", "request_id", "trace_id", "contract_id", "action_id", "operation", "controlled reason", "before and after status", "No event or outbox"):
        assert term in hold
    assert "designated human platform security reviewer" in hold
    assert "current privileged authorization in the verified target organization" in hold
    assert "no inherited grant" in hold
    assert "2555 days after its own recorded time" in data["retention"]["provisioning_approval_evidence"]["hold_audit_retention"]
    assert len(iam["platform_provisioning_authorization"]["human_action_bindings"]["provisioning.approval_hold.manage"]) == 2


def test_admission_expiry_and_hold_visibility_fail_closed():
    ten, _ = artifacts("TEN-1")
    evt, _ = artifacts("EVT-2")
    admission = ten["retention_organization_admission"]
    assert "At expiry refuse issuance, admission and request replay even under hold" in admission["revocation_and_retry"]
    assert "do not infer rollback, reissue or retry the write" in admission["revocation_and_retry"]
    assert "does not grant tenant discovery or tenantless database reads" in admission["approval_and_scope"]
    coverage = evt["primary_transition_audit_retention"]["protected_hold_read_qualification"]
    for requirement in ("independently enforced tenant binding", "every active hold", "fail closed", "active producer sessions", "requalification"):
        assert requirement in coverage


def test_named_bindings_require_explicit_separate_grants():
    ten, _ = artifacts("TEN-1")
    iam, _ = artifacts("IAM-1")
    provisioning = iam["platform_provisioning_authorization"]
    definitions = {item["capability"]: item for item in iam["authorization_model"]["capability_definitions"]}
    actions = ten["retention_organization_admission"]["provisioning_actions"]
    for capability, names in provisioning["human_action_bindings"].items():
        definition = definitions[capability]
        assert definition["allowed_actor_kinds"] == ["human"]
        assert definition["explicit_action_grant_required"] is True
        assert definition["automatic_role_grant"] is False
        for name in names:
            assert actions[name] == capability
    for capability, binding in provisioning["service_action_bindings"].items():
        if capability == "constraints":
            continue
        assert binding["actor_kind"] == "service"
        assert actions[binding["action"]] == capability
    assert "no approval or revocation rights" in provisioning["service_action_bindings"]["constraints"]


def test_admission_transaction_and_behavioral_proof_are_required():
    contract, gates = artifacts("TEN-1")
    locking = contract["retention_organization_admission"]["locking"]
    assert "same PostgreSQL database" in locking
    assert "admission transaction itself" in locking
    gate = next(g for g in gates["gates"] if g["id"] == "TEN-1-TICK135-RECONCILIATION")
    criteria = [case for a in gate["assertions"] if a["type"] == "acceptance_criteria"
                for case in a["details"]["criteria"]]
    for scenario in ("ownerless", "before tenant access", "duplicate issuance",
                     "revocation commits first", "lost commit reply", "after expiry"):
        assert any(scenario in case for case in criteria), scenario
