public with sharing class RazorpayPaymentService {

    // Data returned to the Lightning Web Component
    public class CheckoutData {
        @AuraEnabled
        public Id paymentRecordId { get; set; }

        @AuraEnabled
        public String orderId { get; set; }

        @AuraEnabled
        public String keyId { get; set; }

        @AuraEnabled
        public Integer amount { get; set; }

        @AuraEnabled
        public String currencycode { get; set; }
    }

    @AuraEnabled
    public static CheckoutData createOrder(Id enrollmentId) {

        // 1. Validate the Enrollment ID
        if (enrollmentId == null) {
            throw new AuraHandledException(
                'Enrollment ID is required.'
            );
        }

        // 2. Retrieve the Enrollment and its Course fee
        List<Enrollment__c> enrollments = [
            SELECT Id,
                   Student_Name__c,
                   Email__c,
                   Status__c,
                   Course__c,
                   Course__r.Fee__c
            FROM Enrollment__c
            WHERE Id = :enrollmentId
            LIMIT 1
        ];

        if (enrollments.isEmpty()) {
            throw new AuraHandledException(
                'Enrollment record was not found.'
            );
        }

        Enrollment__c enrollment = enrollments[0];

        // 3. Prevent payment for an already enrolled student
        if (enrollment.Status__c == 'Enrolled') {
            throw new AuraHandledException(
                'This enrollment is already completed.'
            );
        }

        if (enrollment.Course__c == null ||
            enrollment.Course__r.Fee__c == null) {

            throw new AuraHandledException(
                'Please select a course with a valid fee.'
            );
        }

        // 4. Validate the course fee
        Decimal feeInRupees = enrollment.Course__r.Fee__c;

        if (feeInRupees <= 0) {
            throw new AuraHandledException(
                'Course fee must be greater than zero.'
            );
        }

        // Razorpay expects the amount in paise.
        // Example: Rs. 999 becomes 99900 paise.
        Integer amountInPaise =
            (feeInRupees * 100).setScale(0).intValue();

        // Reject fees that cannot be represented exactly in paise.
        if (feeInRupees !=
            (Decimal.valueOf(amountInPaise) / 100)) {

            throw new AuraHandledException(
                'Course fee must have no more than two decimal places.'
            );
        }

        // 5. Get the public Key ID for Razorpay Checkout.
        // Keep the Key ID in Razorpay_Settings__c.Key_Id__c.
        // The Key Secret is managed by the Named Credential.
        String keyId = RazorpayConfig.getKeyId();

        // 6. Prepare the Razorpay order request
        Map<String, Object> requestBody =
            new Map<String, Object>();

        requestBody.put('amount', amountInPaise);
        requestBody.put('currency', 'INR');
        requestBody.put('receipt', String.valueOf(enrollment.Id));

        HttpRequest request = new HttpRequest();

        request.setEndpoint(
            'callout:Razorpay_Test/v1/orders'
        );

        request.setMethod('POST');

        request.setHeader(
            'Content-Type',
            'application/json'
        );

        request.setTimeout(30000);

        request.setBody(JSON.serialize(requestBody));

        // 7. Send the API request.
        // Salesforce Named Credential handles Basic Authentication.
        Http http = new Http();
        HttpResponse response;

        try {
            response = http.send(request);

        } catch (CalloutException ex) {

            System.debug(
                LoggingLevel.ERROR,
                'Razorpay callout failed: ' + ex.getMessage()
            );

            throw new AuraHandledException(
                'Unable to connect to Razorpay. Check the Named Credential and try again.'
            );
        }

        Integer statusCode = response.getStatusCode();
        String responseBody = response.getBody();

        System.debug(
            LoggingLevel.INFO,
            'Razorpay HTTP status: ' + statusCode
        );

        // 8. Handle API errors
        if (statusCode < 200 || statusCode >= 300) {

            System.debug(
                LoggingLevel.ERROR,
                'Razorpay API error response: ' + responseBody
            );

            throw new AuraHandledException(
                'Razorpay order creation failed. HTTP status: '
                + statusCode
                + '. Check the Apex debug log for details.'
            );
        }

        // 9. Parse the successful Razorpay response
        Map<String, Object> orderResponse;

        try {
            orderResponse = (Map<String, Object>)
                JSON.deserializeUntyped(responseBody);

        } catch (Exception ex) {

            System.debug(
                LoggingLevel.ERROR,
                'Invalid Razorpay response: ' + ex.getMessage()
            );

            throw new AuraHandledException(
                'Razorpay returned an invalid order response.'
            );
        }

        String orderId =
            (String) orderResponse.get('id');

        if (String.isBlank(orderId)) {
            throw new AuraHandledException(
                'Razorpay did not return an order ID.'
            );
        }

        // 10. Confirm the returned amount and currency
        Object returnedAmount = orderResponse.get('amount');
        Object returnedCurrency = orderResponse.get('currency');

        if (returnedAmount == null ||
            Decimal.valueOf(String.valueOf(returnedAmount))
                != Decimal.valueOf(amountInPaise) ||
            String.valueOf(returnedCurrency) != 'INR') {

            throw new AuraHandledException(
                'Razorpay order amount or currency does not match.'
            );
        }

        // 11. Create the Salesforce Payment record
        Payment__c payment = new Payment__c();

        payment.Enrollment__c = enrollment.Id;
        payment.Amount__c = feeInRupees;
        payment.Status__c = 'Pending';
        payment.Gateway__c = 'Razorpay';
        payment.Gateway_Order_ID__c = orderId;
        payment.Currency__c = 'INR';

        insert payment;

        // 12. Return checkout details to the LWC
        CheckoutData result = new CheckoutData();

        result.paymentRecordId = payment.Id;
        result.orderId = orderId;
        result.keyId = keyId;
        result.amount = amountInPaise;
        result.currencycode = 'INR';

        return result;
    }
}