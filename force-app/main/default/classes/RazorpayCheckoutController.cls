public with sharing class RazorpayCheckoutController {

    public Payment__c payment { get; private set; }
    public String keyId { get; private set; }

    public String checkoutPaymentId { get; set; }
    public String checkoutOrderId { get; set; }
    public String checkoutSignature { get; set; }
    public String message { get; private set; }

    public RazorpayCheckoutController(
        ApexPages.StandardController standardController
    ) {
        Id paymentId = standardController.getId();

        payment = [
            SELECT Id,
                   Amount__c,
                   Currency__c,
                   Status__c,
                   Gateway_Order_ID__c,
                   Enrollment__c,
                   Enrollment__r.Email__c
            FROM Payment__c
            WHERE Id = :paymentId
            LIMIT 1
        ];

        keyId = RazorpayConfig.getKeyId();

        if (payment.Status__c != 'Pending') {
            message = 'This payment is not pending.';
        }
    }

    public PageReference verifyPayment() {
        if (payment.Status__c == 'Success') {
            message = 'This payment is already verified.';
            return null;
        }

        if (String.isBlank(checkoutPaymentId) ||
            String.isBlank(checkoutOrderId) ||
            String.isBlank(checkoutSignature)) {
            message = 'Missing payment verification details.';
            return null;
        }

        if (checkoutOrderId != payment.Gateway_Order_ID__c) {
            message = 'The returned order ID does not match.';
            return null;
        }

        // The expected order ID comes from Salesforce,
        // not from the browser response.
        String dataToSign =
            payment.Gateway_Order_ID__c + '|' +
            checkoutPaymentId;

        Blob mac = Crypto.generateMac(
            'HmacSHA256',
            Blob.valueOf(dataToSign),
            Blob.valueOf(
                RazorpayConfig.getKeySecretForLearning()
            )
        );

        String expectedSignature =
            EncodingUtil.convertToHex(mac);

        if (!expectedSignature.equalsIgnoreCase(
            checkoutSignature
        )) {
            message = 'Payment signature verification failed.';
            return null;
        }

        // Verify payment status with Razorpay as well.
        HttpRequest req = new HttpRequest();
        req.setEndpoint(
            'callout:Razorpay_Test/v1/payments/' +
            EncodingUtil.urlEncode(
                checkoutPaymentId, 'UTF-8'
            )
        );
        req.setMethod('GET');
        req.setTimeout(20000);

        HttpResponse res = new Http().send(req);

        if (res.getStatusCode() < 200 ||
            res.getStatusCode() >= 300) {
            message = 'Unable to confirm payment status.';
            return null;
        }

        Map<String, Object> details =
            (Map<String, Object>) JSON.deserializeUntyped(
                res.getBody()
            );

        String apiOrderId = (String) details.get('order_id');
        String apiStatus = (String) details.get('status');
        Decimal apiAmount = Decimal.valueOf(
            String.valueOf(details.get('amount'))
        );

        Decimal expectedAmountPaise =
            (payment.Amount__c * 100).setScale(0);

        if (apiOrderId != payment.Gateway_Order_ID__c ||
            apiAmount != expectedAmountPaise) {
            message = 'Payment order or amount mismatch.';
            return null;
        }

        if (apiStatus != 'captured') {
            message =
                'Payment is not captured yet. Status: ' +
                apiStatus;
            return null;
        }

        // Lock the records and check status again to reduce
        // the risk of concurrent or repeated confirmations.
        Payment__c paymentToUpdate = [
            SELECT Id, Status__c, Enrollment__c
            FROM Payment__c
            WHERE Id = :payment.Id
            FOR UPDATE
        ];

        if (paymentToUpdate.Status__c == 'Success') {
            message = 'This payment is already verified.';
            return null;
        }

        paymentToUpdate.Status__c = 'Success';
        paymentToUpdate.Gateway_Payment_ID__c =
            checkoutPaymentId;
        paymentToUpdate.Payment_Date__c = System.now();
        update paymentToUpdate;

        Enrollment__c enrollment = [
            SELECT Id, Status__c
            FROM Enrollment__c
            WHERE Id = :paymentToUpdate.Enrollment__c
            FOR UPDATE
        ];

        enrollment.Status__c = 'Enrolled';
        update enrollment;

        payment.Status__c = 'Success';
        message = 'Payment verified successfully. Enrollment confirmed.';
        return null;
    }
}