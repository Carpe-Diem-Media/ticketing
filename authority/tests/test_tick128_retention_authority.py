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
    def evaluate(document, gate_assertion):
        details = gate_assertion["details"]
        value = document
        for part in details["json_pointer"].strip("/").split("/"):
            value = value[int(part)] if isinstance(value, list) else value[part]
        if value != details["equals"]:
            raise AssertionError("json_pointer_equals mismatch at " + details["json_pointer"])

    evaluate(data, assertion)
    altered = json.loads(json.dumps(data))
    altered["retention"]["tick128_no_expiry_exceptions"][0]["attributes"].append("unlisted")
    with pytest.raises(AssertionError, match="json_pointer_equals mismatch"):
        evaluate(altered, assertion)
    altered = json.loads(json.dumps(data))
    altered["retention"]["tick128_no_expiry_exceptions"].append({"record_type": "unlisted"})
    with pytest.raises(AssertionError, match="json_pointer_equals mismatch"):
        evaluate(altered, assertion)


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


def test_review_corrections_are_present_in_candidate_sources():
    def candidate(doc, version):
        return json.loads((ROOT / 'release-src/current' / doc / version / 'contract.json').read_text())

    ten = candidate('TEN-1', '2.1.1')
    rules = {rule['rule_id']: rule for rule in ten['rules']}
    for rule_id in ('TEN-1-DB-001', 'TEN-1-DB-002'):
        assert 'select_next_retention_org' in rules[rule_id]['text']
    iam = candidate('IAM-1', '4.2.1')
    assert 'evt.audit_hold.manage' in iam['approved_authority_corrections']['capability_action_map']
    assert 'system_action_bindings' in iam['authorization_model']
    evt = candidate('EVT-2', '3.2.1')
    assert 'record_constraints' in evt['primary_transition_audit_retention']
    data_gates = json.loads((ROOT / 'release-src/current/DATA-1/2.0.4/test-gates.json').read_text())
    assert any(g['id'] == 'DATA-1-TICK128-TENANCY' for g in data_gates['gates'])


def test_scoped_rules_and_gates_cover_reviewed_boundaries():
    def gates(doc):
        return json.loads(next((ROOT / 'contracts' / doc / 'extracted').glob(f'{doc}_Test_Gates_v*.json')).read_text())['gates']

    ten = active_contract('TEN-1')
    rules = {r['rule_id']: r['text'] for r in ten['rules']}
    for rule in ('TEN-1-DB-001', 'TEN-1-DB-002'):
        assert 'select_next_retention_org' in rules[rule]
        assert 'TEN-1-OUTBOX-REGISTRY-001' in rules[rule]
    assert 'every write' in rules['TEN-1-DB-001']
    assert 'forced' in rules['TEN-1-DB-001']
    selector = ten['retention_organization_admission']
    for requirement in ('Missing, forged, revoked, stale, cross-purpose or unverifiable', 'without caller-chosen identifiers', 'No tenantless worker', 'one matching tenant job'):
        assert requirement in selector['selector']
    for requirement in ('committed dispatch receipt', 'matching permanent execution proof', 'queued job does not', 'Missing, stale or expired receipts'):
        assert requirement in selector['cycle']
    assert any(g['id'] == 'TEN-1-TICK128-DB' for g in gates('TEN-1'))
    data = active_contract('DATA-1')
    rule = next(r for r in data['rules'] if r['rule_id'] == 'DATA-1-TEN-001')
    assert 'select_next_retention_org' in rule['text'] and 'every other tenant-scoped behavior' in rule['text']
    assert 'Only select_next_retention_org may read the OrganizationAdmission ledger' in rule['text']
    assert 'TEN-1-OUTBOX-REGISTRY-001' in rule['text']
    gate = next(g for g in gates('DATA-1') if g['id'] == 'DATA-1-TICK128-TENANCY')
    assert any(
        a['details']['json_pointer'] == '/rules/1' and a['details']['equals'] == rule
        for a in gate['assertions']
    )
    expiry = data['retention']['canonical_fields']['expires_at_utc']
    assert 'tick128_no_expiry_exceptions' in expiry['notes'] and 'tick128_no_expiry_exceptions' in expiry['required_when']
    primary = ' '.join(data['retention']['primary_transition_audit'])
    for requirement in ('1825 days', 'unheld entries', 'one immutable marker', 'retains original facts indefinitely'):
        assert requirement in primary
    iam = active_contract('IAM-1')
    definitions = {c['capability']: c for c in iam['authorization_model']['capability_definitions']}
    assert definitions['evt.audit_hold.manage']['allowed_roles'] == ['org_owner']
    assert len(iam['approved_authority_corrections']['capability_action_map']['evt.audit_hold.manage']) == 2
    bindings = iam['authorization_model']['system_action_bindings']
    assert 'Tenant unset' in bindings['evt.audit_retention.coordinate']['context']
    assert 'single-org' in bindings['evt.audit_retention.execute']['context']
    assert 'revoked' in bindings['constraints'] and 'human persona decision API' in bindings['constraints']
    constraints = active_contract('EVT-2')['primary_transition_audit_retention']['record_constraints']
    for requirement in ('active or released', 'null until release'):
        assert requirement in constraints['hold']
    assert 'outcome is committed' in constraints['hold_proof'] and 'null for release' in constraints['hold_proof']
    for requirement in ('result is committed', 'only for hold operations', 'only for retention', 'only for hold set', 'null'):
        assert requirement in constraints['replay_execution_proof']


def test_dp_selector_gate_matches_both_transaction_context_rules():
    dp = active_contract("DP-1")
    path = next((ROOT / "contracts/DP-1/extracted").glob("DP-1_Test_Gates_v*.json"))
    gates = json.loads(path.read_text())["gates"]
    gate = next(g for g in gates if g["id"] == "DP-1-TICK128-SELECTOR")
    expected = {
        f"/rules/{index}/statement": rule["statement"]
        for index, rule in enumerate(dp["rules"])
        if rule["id"] in {"DP-002", "DP-003"}
    }
    asserted = {
        a["details"]["json_pointer"]: a["details"]["equals"]
        for a in gate["assertions"]
        if a["mode"] == "automated" and a["type"] == "json_pointer_equals"
        and a["details"]["artifact_kind"] == "contract"
    }
    assert asserted == expected
