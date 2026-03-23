/**
 * Utility to find matching Contacts and to perform merges.
 **/
public without sharing class ContactMergeUtility {
    // Set a default minimum matching confidence threshold
    public Double minimumThreshold = 80.0;

    public final List<Contact> inputs {get; private set;}
    public final String matchWithType;
    public Map<Contact,Contact> matchResults {get; private set;}

    public ContactMergeUtility(final List<Contact> inputs, final String matchWithType) {
        this.inputs = inputs;
        this.matchWithType = matchWithType;
    }

    /**
     * Given an input list of contacts, find their duplicates if any.
     * @param inputs - the contacts for which to find matches
     * @return map containing 1 row per input contact. Payload is the best matching Contact, or null if no match found.
     **/
    public Map<Contact,Contact> match() {
        matchResults = new Map<Contact,Contact>();
        final Datacloud.FindDuplicatesResult[] results = Datacloud.FindDuplicates.findDuplicates(inputs);

        final Map<Id,Contact> enrichedMatches = enrichMatches(results);

        Integer i = 0;
        for (Datacloud.FindDuplicatesResult findDupeResult : results) {
            final Contact currentMaster = inputs[i];
            Datacloud.MatchRecord bestMatch = null;

            for (Datacloud.DuplicateResult dupeResult : findDupeResult.getDuplicateResults()) {
                for (Datacloud.MatchResult matchResult : dupeResult.getMatchResults()) {
                    for (Datacloud.MatchRecord possibleMatchRecord : matchResult.getMatchRecords()) {
                        final Contact current = enrichedMatches.get(possibleMatchRecord.getRecord().Id);

                        if (current == null) {
                            continue;
                        }

                        if (current.TDA_Contact_Type__c == this.matchWithType) {
                            final Double confidence = possibleMatchRecord.getMatchConfidence();

                            if (bestMatch == null) {
                                if (confidence >= minimumThreshold) {
                                    bestMatch = possibleMatchRecord;
                                }
                            } else if (confidence > bestMatch.getMatchConfidence() && confidence >= minimumThreshold) {
                                bestMatch = possibleMatchRecord;
                            }
                        }
                    }
                }
            }

            final Contact bestMatchContact = (bestMatch == null) ? null : (Contact) bestMatch.getRecord();
            matchResults.put(currentMaster, bestMatchContact);
            i++;
        }

        return matchResults;
    }

    /**
     * Iterate through the results and in a bulkified manner, requery the possible matches to
     * get any additional fields that are required.
     **/
    private Map<Id,Contact> enrichMatches(final Datacloud.FindDuplicatesResult[] results) {
        final Set<Id> matchIds = new Set<Id>();
        for (Datacloud.FindDuplicatesResult findDupeResult : results) {
            for (Datacloud.DuplicateResult dupeResult : findDupeResult.getDuplicateResults()) {
                for (Datacloud.MatchResult matchResult : dupeResult.getMatchResults()) {
                    for (Datacloud.MatchRecord matchRecord : matchResult.getMatchRecords()) {
                        matchIds.add(matchRecord.getRecord().Id);
                    }
                }
            }
        }

        return new Map<Id,Contact>([SELECT Id, TDA_Contact_Type__c, FirstName, LastName, Email, Phone, TDA_ODS_Client_ID__c
                                    FROM Contact
                                    WHERE Id IN :matchIds]);
    }

    /**
     * Break the overall process down by saving the matches as lookups on the Contact object.
     * This allows a business process where end users can review the proposed matches and uncheck
     * MergeApproved__c if they disagree with the proposed match.
     */
    public List<Database.SaveResult> saveMatches(final Map<Contact,Contact> matchResults) {
        final List<Contact> contactsToUpdate = new List<Contact>();
        for (Contact duplicate : matchResults.keySet()) {
            final Contact master = matchResults.get(duplicate);
            final Id masterId = (master == null ? null : master.Id);
            contactsToUpdate.add(new Contact(Id = duplicate.Id
                                , MasterContact__c = masterId
                                , MergeApproved__c = (masterId != null)));
        }

        return Database.update(contactsToUpdate, false);
    }

    /**
     * Iterate through the approved prospect merges and execute the physical merges.
     * NOTE: Each Database.merge call consumes one DML statement. Callers must ensure
     * the list size does not exceed the per-transaction DML limit (150). Use
     * ContactMergeBatch.SAFE_MERGE_BATCH_SIZE to stay within limits when running as a batch.
     **/
    public List<Database.MergeResult> processMerges(final List<Contact> toBeMerged, final String duplicateType) {
        List<Database.MergeResult> results = new List<Database.MergeResult>();
        for (Contact duplicate : toBeMerged) {
            if (duplicate.TDA_Contact_Type__c == duplicateType
               && duplicate.MergeApproved__c == true
               && duplicate.MasterContact__c != null) {
                final Contact master = new Contact(Id = duplicate.MasterContact__c);
                results.add(Database.Merge(master, duplicate.Id));
            }
        }
        return results;
    }
}
