public class RazorpayConfig {
    public static String getKeyId() {
        Razorpay_Settings__c settings = Razorpay_Settings__c.getOrgDefaults();
        if (settings == null || String.isBlank(settings.Key_Id__c)) {
            throw new AuraHandledException('Razorpay Key ID is not configured.');
        }
        return settings.Key_Id__c;
    }
    // Sandbox learning only. Do not use this approach as a production secret store.
    public static String getKeySecretForLearning() {
        Razorpay_Settings__c settings = Razorpay_Settings__c.getOrgDefaults();

        if (settings == null || String.isBlank(settings.Key_Secret__c)) {
            throw new AuraHandledException('Razorpay test secret is not configured.');
        }
        return settings.Key_Secret__c;
    }
}