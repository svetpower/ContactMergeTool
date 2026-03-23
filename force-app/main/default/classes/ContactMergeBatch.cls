/**
 * Batchable to run Contact matching (MATCH mode) or Contact merging (MERGE mode).
 *
 * IMPORTANT: In MERGE mode each record consumes one DML statement. Always execute with
 * SAFE_MERGE_BATCH_SIZE or smaller to avoid hitting the 150 DML statements per-transaction limit.
 * Use the static runMatch() / runMerge() factory methods which enforce this automatically.
 **/
public class ContactMergeBatch implements Database.Batchable<SObject>, Database.Stateful {

    public enum OperationType { MATCH, MERGEOP }

    /** Maximum safe batch size for MERGE mode (one DML per merge, limit is 150). **/
    public static final Integer SAFE_MERGE_BATCH_SIZE = 100;
    /** Default batch size for MATCH mode (no per-record DML concern). **/
    public static final Integer SAFE_MATCH_BATCH_SIZE = 200;

    private final String query;
    private final OperationType op;
    private final String duplicateKind;
    private final String matchWithType;
    public Integer recordsProcessed {get; private set;}
    public Integer errorCount {get; private set;}

    /**
     * Constructor with configurable contact type labels.
     * @param q             SOQL query used to select the contacts to process
     * @param opName        'Match' runs duplicate detection; anything else runs merges
     * @param duplicateKind TDA_Contact_Type__c value identifying records to merge (e.g. 'Prospect')
     * @param matchWithType TDA_Contact_Type__c value identifying the merge target type (e.g. 'Client')
     **/
    public ContactMergeBatch(final String q, final String opName,
                             final String duplicateKind, final String matchWithType) {
        this.query = q;
        this.op = (opName != null && opName == 'Match') ? OperationType.MATCH : OperationType.MERGEOP;
        this.duplicateKind = duplicateKind;
        this.matchWithType = matchWithType;
        this.recordsProcessed = 0;
        this.errorCount = 0;
    }

    /**
     * Convenience constructor that defaults to matching Prospects against Clients.
     **/
    public ContactMergeBatch(final String q, final String opName) {
        this(q, opName, 'Prospect', 'Client');
    }

    // ─── Static factory helpers ──────────────────────────────────────────────

    /**
     * Start a MATCH batch job using the default Prospect→Client type pairing.
     **/
    public static Id runMatch() {
        final String q = 'SELECT Id, FirstName, LastName, AccountId, TDA_Contact_Type__c, Email, Phone '
                       + 'FROM Contact WHERE TDA_Contact_Type__c = \'Prospect\'';
        return Database.executeBatch(new ContactMergeBatch(q, 'Match'), SAFE_MATCH_BATCH_SIZE);
    }

    /**
     * Start a MERGE batch job for all approved Prospect→Client merges.
     * Uses SAFE_MERGE_BATCH_SIZE to stay within the per-transaction DML limit.
     **/
    public static Id runMerge() {
        final String q = 'SELECT Id, TDA_Contact_Type__c, MergeApproved__c, MasterContact__c '
                       + 'FROM Contact WHERE TDA_Contact_Type__c = \'Prospect\' AND MergeApproved__c = true';
        return Database.executeBatch(new ContactMergeBatch(q, 'Merge'), SAFE_MERGE_BATCH_SIZE);
    }

    // ─── Batchable interface ─────────────────────────────────────────────────

    public Database.QueryLocator start(Database.BatchableContext BC) {
        return Database.getQueryLocator(query);
    }

    public void execute(Database.BatchableContext BC, List<Contact> scope) {
        final ContactMergeUtility util = new ContactMergeUtility(scope, matchWithType);

        if (this.op == OperationType.MATCH) {
            for (Database.SaveResult current : util.saveMatches(util.match())) {
                this.recordsProcessed++;
                this.errorCount += (current.isSuccess() ? 0 : 1);
            }
        } else {
            for (Database.MergeResult current : util.processMerges((List<Contact>) scope, duplicateKind)) {
                this.recordsProcessed++;
                this.errorCount += (current.isSuccess() ? 0 : 1);
            }
        }
    }

    public void finish(Database.BatchableContext BC) {
        System.debug(LoggingLevel.INFO, 'ContactMergeBatch finished — recordsProcessed: '
                     + this.recordsProcessed + ', errorCount: ' + this.errorCount);
    }
}
