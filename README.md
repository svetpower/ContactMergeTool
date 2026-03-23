# Contact Merge Tool

A Salesforce DX project that identifies and merges duplicate **Prospect** contacts into their matching **Client** contacts using the Salesforce `Datacloud.FindDuplicates` API.

---

## Overview

Contacts in this org carry a custom picklist field `TDA_Contact_Type__c` with two values:

| Value | Meaning |
|-------|---------|
| `Prospect` | A lead-stage contact that may duplicate an existing Client |
| `Client` | The authoritative contact record |

The tool runs in two stages:

1. **Match** — for each Prospect, find the best-confidence Client duplicate (above a configurable threshold) and record it on `MasterContact__c`. The `MergeApproved__c` checkbox is automatically set to `true` for any Prospect that receives a match.
2. **Review** *(manual step)* — users with the `Prospect Merge Review` permission set open the Contact list view and uncheck `MergeApproved__c` on any proposed merge they disagree with.
3. **Merge** — all Prospects where `MergeApproved__c = true` are physically merged into their linked Client. The Prospect record is deleted and its related records (Activities, Cases, etc.) are re-parented to the Client.

---

## Custom Metadata

### Fields on Contact

| API Name | Type | Purpose |
|----------|------|---------|
| `TDA_Contact_Type__c` | Picklist (restricted) | `Client` or `Prospect` |
| `TDA_ODS_Client_ID__c` | Text(50), External ID | Unique identifier from the source ODS system |
| `MasterContact__c` | Lookup(Contact) | Points from a Prospect to the winning Client |
| `MergeApproved__c` | Checkbox | Approves the Prospect for merging |

### Matching Rule

`TDA_Prospect_Matching` — exact match on **AccountId**, **FirstName**, and **LastName** (all `NullNotAllowed`). Records with blank names or no Account are excluded from matching.

### Duplicate Rule

`TDA_Prospect_Duplicate_Rule` — active rule that invokes `TDA_Prospect_Matching` for Prospect inserts. `BypassSharingRules` is set intentionally so duplicate detection works across sharing boundaries (admin/batch use only).

### Validation Rules

| Rule | When it fires |
|------|--------------|
| `Prospect_Merge_Rule` | Prevents setting `MergeApproved__c = true` on a Prospect that has no `MasterContact__c` |
| `Prospect_Master_Prospects_Only` | Prevents a Client contact from having `MasterContact__c` populated |

Both rules are currently **inactive** pending deployment verification.

---

## Apex Classes

### `ContactMergeUtility` (`without sharing`)

Core logic class. Runs as an admin-context operation; FLS and sharing are intentionally bypassed.

| Method | Description |
|--------|-------------|
| `match()` | Calls `Datacloud.FindDuplicates` on the input list and returns a `Map<Contact, Contact>` (Prospect → best Client match, or `null`) |
| `saveMatches(matchResults)` | Bulk-updates Prospects with `MasterContact__c` and `MergeApproved__c` |
| `processMerges(toBeMerged, duplicateType)` | Executes `Database.merge` for each approved Prospect. **One DML statement per record** — see batch size limits below. |

**Constructor:**
```apex
new ContactMergeUtility(List<Contact> inputs, String matchWithType)
```

**Configurable threshold:**
```apex
ContactMergeUtility util = new ContactMergeUtility(prospects, 'Client');
util.minimumThreshold = 90.0; // default is 80.0
util.match();
```

---

### `ContactMergeBatch` (`public`, implements `Database.Batchable`, `Database.Stateful`)

Batch wrapper that runs either the Match or Merge phase.

**Important:** `Database.merge` consumes one DML statement per record. The per-transaction limit is 150. Always run Merge mode with `SAFE_MERGE_BATCH_SIZE` (100) or smaller.

#### Batch size constants

```apex
ContactMergeBatch.SAFE_MERGE_BATCH_SIZE  // 100 — use for Merge mode
ContactMergeBatch.SAFE_MATCH_BATCH_SIZE  // 200 — use for Match mode
```

#### Running from Anonymous Apex (recommended)

```apex
// Stage 1: find and save matches
Id matchJob = ContactMergeBatch.runMatch();

// Stage 2: after review, execute merges
Id mergeJob = ContactMergeBatch.runMerge();
```

The scripts in `scripts/apex/` wrap these calls:

| Script | Action |
|--------|--------|
| `scripts/apex/runMatch.apex` | Start the Match batch |
| `scripts/apex/runMerge.apex` | Start the Merge batch |
| `scripts/soql/pendingMerges.soql` | Query Prospects awaiting review |

#### Advanced: custom contact types

```apex
String q = 'SELECT Id, TDA_Contact_Type__c, MergeApproved__c, MasterContact__c '
         + 'FROM Contact WHERE TDA_Contact_Type__c = \'Lead\'';
Database.executeBatch(
    new ContactMergeBatch(q, 'Merge', 'Lead', 'Customer'),
    ContactMergeBatch.SAFE_MERGE_BATCH_SIZE
);
```

---

## Permission Sets

| Permission Set | Intended Users | Access Granted |
|---------------|---------------|----------------|
| `Prospect Merge Review` | Business reviewers | Read Contact, read `MasterContact__c`, edit `MergeApproved__c` |
| `Prospect Merge Admin` | Admins / batch operators | All of the above + edit `MasterContact__c` + Apex class access |

---

## Deployment Order

Deploy in this order to avoid dependency errors:

1. Custom fields (`TDA_Contact_Type__c`, `TDA_ODS_Client_ID__c`, `MasterContact__c`, `MergeApproved__c`)
2. Matching rule (`TDA_Prospect_Matching`)
3. Duplicate rule (`TDA_Prospect_Duplicate_Rule`)
4. Validation rules (`Prospect_Merge_Rule`, `Prospect_Master_Prospects_Only`)
5. Apex classes (`ContactMergeUtility`, `ContactMergeBatch`)
6. Permission sets

---

## Running Tests

```bash
sf apex run test --class-names ContactMergeUtility_Test ContactMergeBatch_Test --result-format human --synchronous
```

Test data is loaded from static resources (`TestAccounts.txt`, `TestContacts.txt`) via `Test.loadData`. The `Contact.Title` field is used in test data as a carrier for the expected `TDA_ODS_Client_ID__c` match value (see test class comments for details).

---

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for a full history of changes.
