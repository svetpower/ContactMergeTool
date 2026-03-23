@IsTest
public class ContactMergeBatch_Test {

    @testSetup
    public static void setup() {
        Test.loadData(Account.sObjectType, 'TestAccounts');
        Test.loadData(Contact.sObjectType, 'TestContacts');
    }

    private static testMethod void testMatchMode() {
        Test.startTest();
        Database.executeBatch(
            new ContactMergeBatch(
                'SELECT Id FROM Contact WHERE TDA_Contact_Type__c = \'Prospect\'',
                'Match'
            ),
            ContactMergeBatch.SAFE_MATCH_BATCH_SIZE
        );
        Test.stopTest();

        // At least one Prospect should have been matched to a Client
        final List<Contact> matched = [SELECT Id FROM Contact
                                        WHERE TDA_Contact_Type__c = 'Prospect'
                                          AND MasterContact__c != null];
        System.assert(!matched.isEmpty(), 'Expected at least one Prospect to be matched');

        // John Fletcher (AccountId 5) has no Client counterpart and must not receive a match
        final List<Contact> fletchers = [SELECT Id, MasterContact__c FROM Contact
                                          WHERE TDA_Contact_Type__c = 'Prospect'
                                            AND LastName = 'Fletcher'];
        System.assert(!fletchers.isEmpty(), 'Fletcher test record missing from test data');
        for (Contact c : fletchers) {
            System.assertEquals(null, c.MasterContact__c,
                'John Fletcher should not have been matched to any Client');
        }
    }

    private static testMethod void testMergeMode() {
        // Set up matches before starting the batch
        final List<Contact> prospects = [SELECT Id, Name, TDA_Contact_Type__c, Email, Phone,
                                                Title, TDA_ODS_Client_ID__c
                                          FROM Contact
                                          WHERE TDA_Contact_Type__c = 'Prospect'
                                          LIMIT 1000];

        ContactMergeUtility merger = new ContactMergeUtility(prospects, 'Client');
        merger.match();
        merger.saveMatches(merger.matchResults);

        // Capture approved merge count before the batch runs so we can assert the right number later
        final Integer expectedMergeCount = [SELECT COUNT() FROM Contact
                                             WHERE TDA_Contact_Type__c = 'Prospect'
                                               AND MergeApproved__c = true
                                               AND MasterContact__c != null];
        System.assert(expectedMergeCount > 0, 'Test setup failed: no Prospects approved for merge');

        Test.startTest();
        Database.executeBatch(
            new ContactMergeBatch(
                'SELECT Id, TDA_Contact_Type__c, MergeApproved__c, MasterContact__c '
                + 'FROM Contact WHERE TDA_Contact_Type__c = \'Prospect\'',
                'Merge'
            ),
            ContactMergeBatch.SAFE_MERGE_BATCH_SIZE
        );
        Test.stopTest();

        // Merged Prospects are soft-deleted; verify the correct number were removed
        final Integer deletedCount = [SELECT COUNT() FROM Contact
                                       WHERE TDA_Contact_Type__c = 'Prospect'
                                         AND isDeleted = true
                                       ALL ROWS];
        System.assertEquals(expectedMergeCount, deletedCount,
            'Number of deleted Prospects does not match the number that were approved for merge');

        // No Prospects with an active MasterContact link should remain in live data
        System.assert([SELECT Id FROM Contact
                        WHERE TDA_Contact_Type__c = 'Prospect'
                          AND MasterContact__c != null].isEmpty(),
            'Expected all matched Prospects to be merged and removed from live data');
    }
}
