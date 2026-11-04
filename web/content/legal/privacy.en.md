# Swift Registry Privacy Policy

> Effective date: 2026-11-05

Object (the Company) maintains this policy to protect personal information and handle related complaints under Korea's Personal Information Protection Act.

## 1. Information and purposes

- Email, name and password hash: registration, account identification, login and account recovery emails.
- IP address, request time and audit records: collected during use to prevent abuse and respond to security incidents.
- Session cookies: created at login to maintain authentication.
- Payment method identifier (billing key) and payment history: collected on payment registration for recurring paid-plan billing.

The Company does not store raw card numbers. TossPayments processes payment details.

## 2. Retention

- Account information: until account deletion.
- Contracts, withdrawal and payment records: five years under Korea's Act on Consumer Protection in Electronic Commerce.
- Consumer complaints and dispute records: three years under the same Act.
- Connection records: three months under Article 41(2)(2) of the Enforcement Decree of the Protection of Communications Secrets Act.

## 3. Processing arrangements

- TossPayments: payment processing in the Republic of Korea.
- The Company operates its own PostgreSQL database and MinIO package storage. MinIO's S3-compatible region identifier ap-northeast-2 does not mean AWS Seoul hosting.
- Email is disabled by default in the production configuration. The default region for the optional AWS SES configuration is Seoul (ap-northeast-2); SMTP is also configurable. Available configuration options do not establish that processing is entrusted to AWS or a particular SMTP provider.
- The provider and actual region of external backup storage cannot be determined from the repository's production configuration. We do not characterize it as AWS S3 Seoul backup. Before introducing or changing external processing, we will publish the actual provider and location in this policy.

## 4. International transfers

We do not presume international transfers that the production configuration does not establish. Before introducing such transfers, we will disclose the recipient, country, information, purpose, timing and method, retention period and refusal procedure, and complete the required steps.

## 5. Security measures

- Passwords are hashed with bcrypt; tokens and sessions with peppered SHA-256.
- Data is transmitted over HTTPS.
- Audit records are protected against modification and deletion.
- Tokens, cookies, passwords and signed URLs are removed from logs.
- Access is limited to operators.

## 6. Your rights

You may request access, correction, deletion or suspension of processing. Use account settings or the contact below.

## 7. Privacy officer

- Name: Jaemyeong Jin (진재명)
- Email: contact@object.so

## 8. Changes

Changes will be announced on this page seven days before taking effect.
