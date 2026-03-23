# Changelog

All notable changes to this project are documented here.

---

## [Unreleased]

---

## [2026-03-23] — Org UI Usage Guide

### Added — "Using the Tool in the Org UI" section in README

Added a step-by-step guide explaining how to operate the Contact Merge Tool through the Salesforce org UI without requiring direct code access. Covers:

- Deploying source and assigning `Prospect Merge Review` / `Prospect Merge Admin` permission sets
- Running the Match batch via Developer Console or VS Code Anonymous Apex
- Setting up a Contact List View with merge-specific columns and filters for reviewer workflows
- Unchecking `MergeApproved__c` to veto individual matches before merge
- Running the Merge batch once review is complete
- Adding custom fields to the Contact page layout manually if needed
- End-to-end flow summary diagram

---

## [2026-03-23] — Code Review Fixes

### Fixed — Governor Limit Risk (`ContactMergeBatch`)

`Database.merge` consumes one DML statement per record and the per-transaction limit is 150. The batch was previously using the platform default scope of 200, which would exceed this limit on any non-trivial dataset in Merge mode.

- Added constants `SAFE_MERGE_BATCH_SIZE = 100` and `SAFE_MATCH_BATCH_SIZE = 200` to `ContactMergeBatch`.
- Added static factory methods `ContactMergeBatch.runMatch()` and `ContactMergeBatch.runMerge()` that enforce safe batch sizes automatically. Callers should prefer these over constructing the batch directly.
- Updated both test classes to pass an explicit batch size using these constants.

### Fixed — Inverted Validation Rule Formulas

Both validation rules were inactive but had formulas that were the opposite of their stated intent; activating them would have broken the core workflow.

- **`Prospect_Merge_Rule`**: formula previously fired when `MasterContact__c` was *set* and approved (blocking valid merges). Fixed to fire when `MasterContact__c` is *blank* and `MergeApproved__c` is `true`, correctly blocking premature approval.
- **`Prospect_Master_Prospects_Only`**: formula previously fired on Prospect records that had a master (blocking the normal match result). Fixed to fire on `Client` records that have `MasterContact__c` populated, correctly preventing Clients from being flagged as duplicates.

### Fixed — Missing Sharing Declaration (`ContactMergeUtility`)

The class had no sharing keyword, leaving its behavior implicit. Added `without sharing` explicitly to document that this is an intentional admin/batch-context operation and to prevent accidental future changes from introducing sharing enforcement that would break cross-user matching.

### Fixed — Null Safety in `enrichMatches` / `match()`

If `Datacloud.FindDuplicates` returned a match record whose Id was not present in the enrichment SOQL result (e.g. due to a deleted record between the two calls), accessing `current.TDA_Contact_Type__c` on a `null` reference would throw a `NullPointerException`. Added an explicit null guard (`if (current == null) { continue; }`) before the type check.

Additionally, tightened the `bestMatch` replacement logic: previously, once `bestMatch` was set, a replacement candidate only needed higher confidence — without re-checking the minimum threshold. The replacement now also re-validates confidence against `minimumThreshold`.

### Fixed — Field Name Case Inconsistency

`ContactMergeUtility.enrichMatches` referenced `TDA_ODS_Client_Id__c` (lowercase `d`) in the SOQL query while the field is defined as `TDA_ODS_Client_ID__c` (uppercase `D`). Apex is case-insensitive for field names so this worked at runtime, but it was inconsistent with every other reference in the project. Corrected to `TDA_ODS_Client_ID__c` throughout.

### Fixed — Misleading Javadoc (`ContactMergeUtility.match`)

The `@param masters` comment read "the accounts for which to find matches". The parameter is a list of Contacts, not Accounts. Updated to `@param inputs — the contacts for which to find matches`.

### Changed — Batch Contact Types Made Configurable (`ContactMergeBatch`)

`duplicateKind` and `matchWithType` were previously private constants hardcoded to `'Prospect'` and `'Client'`. Added a full constructor that accepts both as parameters, and a convenience overload that defaults to the original values for backward compatibility.

```apex
// Convenience (defaults to Prospect / Client)
new ContactMergeBatch(query, 'Match')

// Full control
new ContactMergeBatch(query, 'Match', 'Lead', 'Customer')
```

### Changed — Class Visibility (`ContactMergeBatch`)

Changed from `global` to `public`. The class is not part of a managed package and has no external callers requiring `global` visibility. `public` is sufficient and reduces the API surface.

### Changed — API Version Upgrade

Upgraded all four Apex class metadata files from API version **48.0** (Spring '20) to **63.0** (Spring '25).

| File |
|------|
| `ContactMergeUtility.cls-meta.xml` |
| `ContactMergeBatch.cls-meta.xml` |
| `ContactMergeUtility_Test.cls-meta.xml` |
| `ContactMergeBatch_Test.cls-meta.xml` |

### Changed — `System.debug` Cleanup (`ContactMergeUtility`)

Removed verbose `System.debug` calls from inside nested loops in `match()`. These generated excessive log volume in bulk scenarios and provided little diagnostic value beyond what structured error handling already surfaces. A single summary log at `LoggingLevel.INFO` is retained in `ContactMergeBatch.finish()`.

### Improved — Test Assertions

#### `ContactMergeUtility_Test`

- Added a doc comment explaining the `Title`-field convention used in test data (where `Contact.Title` stores the expected `TDA_ODS_Client_ID__c` of the intended match).
- Assertion messages now include the Contact name for easier failure diagnosis.
- `testMergeDuplicates`: replaced the post-merge count assertion (which compared against a pre-match list that could be stale) with a SOQL `COUNT()` against `Title != null` Prospects, which directly reflects the test data's expectation.

#### `ContactMergeBatch_Test`

- **Match test**: added an assertion that John Fletcher (the only Prospect with no matching Client in the test data) receives no `MasterContact__c` after the batch runs. This catches false-positive matches.
- **Merge test** (significant): the previous assertion checked that no Prospects with `MergeApproved__c = true` remained after the batch — but merged Prospects are *deleted* and thus invisible to a normal query, making the assertion pass vacuously even if zero merges occurred. Replaced with:
  1. A count of approved Prospects captured *before* the batch runs.
  2. A post-batch count of deleted Prospects using `ALL ROWS`, asserted to equal the pre-batch approved count.
  3. A secondary assertion that no Prospects with an active `MasterContact__c` remain in live data.

### Improved — Permission Sets (Contact Object CRUD)

Both permission sets previously granted only field-level permissions. Without object-level access, users on restrictive profiles may not be able to read or edit Contact records at all. Added `Read` and `Edit` object permissions for Contact to both permission sets.

| Permission Set | Change |
|---------------|--------|
| `Prospect Merge Review` | Added Contact: Read, Edit |
| `Prospect Merge Admin` | Added Contact: Read, Edit |

### Removed — Unneeded Standard Field Metadata

27 standard Contact field XML files were present in source control but contained no meaningful customization (most only had a `trackFeedHistory` stub). These added diff noise and unnecessary deploy surface. Removed:

`AccountId`, `AssistantName`, `AssistantPhone`, `Birthdate`, `CanAllowPortalSelfReg`, `Department`, `Description`, `DoNotCall`, `Email`, `Fax`, `HasOptedOutOfEmail`, `HasOptedOutOfFax`, `HomePhone`, `IndividualId`, `Jigsaw`, `LastCURequestDate`, `LastCUUpdateDate`, `LeadSource`, `MailingAddress`, `MobilePhone`, `Name`, `OtherAddress`, `OtherPhone`, `OwnerId`, `Phone`, `ReportsToId`, `Title`

The four custom field files (`MasterContact__c`, `MergeApproved__c`, `TDA_Contact_Type__c`, `TDA_ODS_Client_ID__c`) are retained.

### Replaced — Placeholder Scripts

Removed the default Salesforce DX template scripts (`hello.apex`, `account.soql`) and replaced them with project-specific scripts:

| File | Purpose |
|------|---------|
| `scripts/apex/runMatch.apex` | Execute `ContactMergeBatch.runMatch()` to start the match phase |
| `scripts/apex/runMerge.apex` | Execute `ContactMergeBatch.runMerge()` to start the merge phase |
| `scripts/soql/pendingMerges.soql` | Query Prospects awaiting review before merge |

### Replaced — README

Replaced the boilerplate Salesforce DX README with project-specific documentation covering the tool's architecture, metadata, Apex API, permission sets, deployment order, and test instructions.

---

## Prior History

| Commit | Summary |
|--------|---------|
| `6a85274` | Add MIT license |
| `bc2c376` | Updated README |
| `5ee31fd` | Rename PermissionSets extension |
| `2c40ea0` | Revised matching rules |
| `b2a4828` | Add PermissionSets |
| `fc56fea` | Limit number of records per match batch |
| `31eabb1` | ContactMergeBatch implementation |
| `6d6ddc7` | Update .gitignore |
| `3bfa645` | Improve test data and coverage |
