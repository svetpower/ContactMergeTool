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

## Using the Tool in the Org UI

The tool has no custom UI component — it is driven by standard Salesforce list views and Contact record pages, with Anonymous Apex used to trigger the batch jobs. The full end-to-end workflow is below.

### Prerequisites

Push source to the org and assign permission sets:

```bash
sf project deploy start
```

In Setup → **Permission Sets**, assign the right set to each user:

| Who | Permission Set |
|-----|---------------|
| Business reviewers who approve or reject matches | `Prospect Merge Review` |
| Admins who run the batch jobs | `Prospect Merge Admin` |

---

### Step 1 — Run the Match Batch

Open the **Developer Console** (Setup → Developer Console → Debug → Open Execute Anonymous Window) and run:

```apex
Id jobId = ContactMergeBatch.runMatch();
System.debug('Match batch job started: ' + jobId);
```

Alternatively, open `scripts/apex/runMatch.apex` in VS Code and use **SFDX: Execute Anonymous Apex with Editor Contents**.

Monitor progress at **Setup → Apex Jobs**.

---

### Step 2 — Review Proposed Matches

Create a **Contact List View** so reviewers can inspect and approve matches:

**Suggested columns:**
- Contact Name
- `TDA_Contact_Type__c` (Type)
- `MasterContact__c` (Proposed Client Match)
- `MergeApproved__c` (Approved for Merge)

**Filter:**
- `TDA_Contact_Type__c` equals `Prospect`
- `MasterContact__c` is not blank

You can also query pending merges directly using `scripts/soql/pendingMerges.soql` in the Developer Console Query Editor or VS Code.

Reviewers open individual Contact records and **uncheck `MergeApproved__c`** on any row they disagree with. The `Prospect_Merge_Rule` validation rule prevents anyone from setting `MergeApproved__c = true` unless a Master Contact is already linked.

---

### Step 3 — Run the Merge Batch

Once review is complete, an admin runs:

```apex
Id jobId = ContactMergeBatch.runMerge();
System.debug('Merge batch job started: ' + jobId);
```

Or use `scripts/apex/runMerge.apex` from VS Code. This picks up only Prospects where `MergeApproved__c = true` and `MasterContact__c` is populated. Each Prospect is merged into its Client — the Prospect record is deleted and its related records (Activities, Cases, etc.) are re-parented to the Client.

---

### Adding Fields to the Contact Page Layout

The fields are included in the deployed page layout. If they are not visible after deployment, add them manually in Setup → **Object Manager → Contact → Page Layouts → Contact Layout**:

- `TDA_Contact_Type__c`
- `TDA_ODS_Client_ID__c`
- `MasterContact__c`
- `MergeApproved__c`

---

### End-to-End Flow

```
Admin runs runMatch.apex
        ↓
Prospects get MasterContact__c populated and MergeApproved__c = true
        ↓
Reviewers open Contact list view — uncheck MergeApproved__c on bad matches
        ↓
Admin runs runMerge.apex
        ↓
Approved Prospects merged into Clients — Prospect records deleted
```

> **Note:** There is currently no in-org button or Flow to trigger the batch jobs. An admin must use the Developer Console or VS Code to run the Anonymous Apex scripts above.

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
