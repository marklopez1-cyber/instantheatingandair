-- ServiceIQ: refunds on service-plan (membership) payments. A refund is stored as a negative
-- membership payment linked to the payment it refunds, so recurring revenue in Reports is net.
alter table public.membership_payments add column if not exists refund_of text;   -- external_id of the payment refunded
alter table public.membership_payments add column if not exists note text;
alter table public.membership_payments add column if not exists method text;      -- card (Stripe) / check / cash / other
create index if not exists membership_payments_membership on public.membership_payments(membership_id, paid_at desc);
