"""
The single way the application writes to the payment ledger.

Every CAPTURED payment gets its legal document (invoice FPI / credit note FPC) in the SAME transaction,
numbered by the stored procedure sp_issue_document, which locks the counter row with SELECT ... FOR UPDATE.
If anything later in the transaction fails, MySQL rolls back the payment, the document and the counter
together, so numbers stay gapless and are never reused. Card numbers are never stored: only the last 4 digits.
"""
import re


def last4(card_number: str | None) -> str | None:
    digits = re.sub(r"\D", "", card_number or "")
    return digits[-4:] if len(digits) >= 12 else None


def record_payment(tx, *, payment_type, amount, method, status, provider_ref,
                   order_id=None, allocation_id=None, card_number=None):
    payment_id = tx.insert(
        "INSERT INTO Payments (order_id, allocation_id, payment_type, amount, currency, method, card_last4, status, provider_ref) "
        "VALUES (%s, %s, %s, %s, 'TRY', %s, %s, %s, %s)",
        (order_id, allocation_id, payment_type, amount, method,
         last4(card_number) if method == "CARD" else None, status, provider_ref))
    document_no = None
    if status == "CAPTURED":
        tx.execute("CALL sp_issue_document(%s, NULL, @fp_document_no)", (payment_id,))
        document_no = tx.scalar("SELECT @fp_document_no")
    return payment_id, document_no
