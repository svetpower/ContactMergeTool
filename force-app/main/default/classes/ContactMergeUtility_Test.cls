@isTest
public class ContactMergeUtility_Test {

    /**
     * Test data convention: the Contact.Title field stores the expected TDA_ODS_Client_ID__c
     * of the Client the Prospect should be matched to. A blank Title means no match is expected.
     * This avoids adding a test-only field to the schema while keeping expectations co-located
     * with the data in TestContacts.txt.
     **/
    @testSetup
    public static void setup() {
        Test.loadData(Account.sObjectType, 'TestAccounts');
        Test.loadData(Contact.sObjectType, 'TestContacts');
    }

    public static testMethod void testMatching() {
        final List<Contact> prospects = [SELECT Id, Name, TDA_Contact_Type__c, Email, Phone,
                                                Title, TDA_ODS_Client_ID__c
                                         FROM Contact
                                         WHERE TDA_Contact_Type__c = 'Prospect'
                                         LIMIT 1000];

        Test.startTest();
        ContactMergeUtility merger = new ContactMergeUtility(prospects, 'Client');
        merger.match();
        Test.stopTest();

        final Map<Contact,Contact> matchResults = merger.matchResults;

        for (Contact current : prospects) {
            final Contact match = matchResults.get(current);
            final String expectedClientId = current.Title;

            Contact currentMatch = (match == null)
                ? null
                : [SELECT Id, TDA_ODS_Client_ID__c, TDA_Contact_Type__c
                   FROM Contact
                   WHERE Id = :match.Id];

            final String actualClientId = currentMatch == null ? null : currentMatch.TDA_ODS_Client_ID__c;

            if (String.isNotBlank(expectedClientId)) {
                System.assertEquals(expectedClientId, actualClientId,
                    'Expected a match for Prospect: ' + current.Name);
            } else {
                System.assertEquals(null, actualClientId,
                    'Did not expect a match for Prospect: ' + current.Name);
            }
        }
    }

    private static testMethod void testSaveMatches() {
        final List<Contact> prospects = [SELECT Id, Name, TDA_Contact_Type__c, Email, Phone,
                                                Title, TDA_ODS_Client_ID__c
                                         FROM Contact
                                         WHERE TDA_Contact_Type__c = 'Prospect'
                                         LIMIT 1000];
        final Set<Id> prospectIds = new Map<Id,Contact>(prospects).keySet();

        ContactMergeUtility merger = new ContactMergeUtility(prospects, 'Client');
        merger.match();

        Test.startTest();
        for (Database.SaveResult currentResult : merger.saveMatches(merger.matchResults)) {
            final String errorMsg = currentResult.getErrors().isEmpty()
                ? 'Unknown failure'
                : currentResult.getErrors()[0].getMessage();
            System.assert(currentResult.isSuccess(), errorMsg);
        }
        Test.stopTest();

        for (Contact current : [SELECT Id, Name, Title, MasterContact__c,
                                        MasterContact__r.TDA_ODS_Client_ID__c, MergeApproved__c
                                 FROM Contact
                                 WHERE Id IN :prospectIds]) {
            final String expectedClientId = String.isBlank(current.Title) ? null : current.Title;
            final String actualClientId = current.MasterContact__c == null
                ? null
                : current.MasterContact__r.TDA_ODS_Client_ID__c;

            System.assertEquals(expectedClientId, actualClientId,
                'Unexpected MasterContact for Prospect: ' + current.Name);
            System.assertEquals(!String.isBlank(expectedClientId), current.MergeApproved__c,
                'MergeApproved flag set incorrectly for Prospect: ' + current.Name);
        }
    }

    private static testMethod void testMergeDuplicates() {
        final List<Contact> prospects = [SELECT Id, Name, TDA_Contact_Type__c, Email, Phone,
                                                Title, TDA_ODS_Client_ID__c
                                         FROM Contact
                                         WHERE TDA_Contact_Type__c = 'Prospect'
                                         LIMIT 1000];

        // Prospects with a non-blank Title are expected to be merged (see test data convention above)
        final Integer expectedMergeCount = [SELECT COUNT() FROM Contact
                                             WHERE TDA_Contact_Type__c = 'Prospect'
                                               AND Title != null AND Title != ''];

        ContactMergeUtility merger = new ContactMergeUtility(prospects, 'Client');
        merger.match();

        for (Database.SaveResult currentResult : merger.saveMatches(merger.matchResults)) {
            final String errorMsg = currentResult.getErrors().isEmpty()
                ? 'Unknown failure'
                : currentResult.getErrors()[0].getMessage();
            System.assert(currentResult.isSuccess(), errorMsg);
        }

        Test.startTest();

        final List<Contact> duplicates = [SELECT Id, Name, TDA_Contact_Type__c, Email, Phone,
                                                 Title, TDA_ODS_Client_ID__c,
                                                 MergeApproved__c, MasterContact__c
                                          FROM Contact
                                          WHERE TDA_Contact_Type__c = 'Prospect'
                                            AND MergeApproved__c = true
                                            AND MasterContact__c != null
                                          LIMIT 1000];

        final List<Database.MergeResult> results = merger.processMerges(duplicates, 'Prospect');

        Test.stopTest();

        for (Database.MergeResult current : results) {
            final String errorMessage = current.isSuccess() || current.getErrors().isEmpty()
                ? 'No error'
                : current.getErrors()[0].getMessage();
            System.assert(current.isSuccess(), 'Merge failed: ' + errorMessage);
        }

        // Merged Prospects are soft-deleted; verify the exact expected count was removed
        final Integer deletedCount = [SELECT COUNT() FROM Contact
                                       WHERE TDA_Contact_Type__c = 'Prospect'
                                         AND isDeleted = true
                                       ALL ROWS];
        System.assertEquals(expectedMergeCount, deletedCount,
            'Actual number of merged (deleted) Prospects does not match expected count');
    }
}
