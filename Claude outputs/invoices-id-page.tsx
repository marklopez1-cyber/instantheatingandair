import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import PaymentPanel from "@/components/payment-panel";
import InvoiceSend from "@/components/invoice-send";
import InvoiceLinesEdit from "@/components/invoice-lines-edit";
import InvoiceParts from "@/components/invoice-parts";
import InvoiceInventoryUsage from "@/components/invoice-inventory-usage";
import InvoiceDeposit from "@/components/invoice-deposit";
import MemberDiscount from "@/components/member-discount";
import DeleteInvoiceButton from "@/components/delete-invoice-button";
import { money } from "@/lib/format";
import { PhoneLink, EmailLink, AddressLink } from "@/components/contact-links";
import { fmtDate as fmtDateTZ } from "@/lib/tz";
import { getCompanyTz } from "@/lib/company-tz";

export const dynamic = "force-dynamic";

export default async function InvoiceDetail({ params }: { params: { id: string } }) {
  const supabase = supabaseServer();
  const tz = await getCompanyTz();
  const fmtDate = (d: any) => (d ? fmtDateTZ(d, tz) : null);
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) redirect("/login");
  const { data: me } = await supabase.from("profiles").select("role").eq("id", user.id).single();
  const role = (me?.role as string) ?? "tech";
  const isAdmin = role === "admin" || role === "owner";
  // RLS scopes access: a technician who isn't assigned to this invoice's job gets no row → 404.
  const { data: inv } = await supabase.from("invoices").select("*, customer:customers(id,name,first_name,email,phone,address_line,city,state,postal), job:jobs(property_id)").eq("id", params.id).single();
  if (!inv) notFound();
  // Prefer the job's service location; fall back to the customer's address.
  let prop: any = null;
  if ((inv as any).job?.property_id) { const { data } = await supabase.from("properties").select("address_line,city,state,postal").eq("id", (inv as any).job.property_id).maybeSingle(); prop = data; }
  const addrSrc = prop || inv.customer || {};
  const address = [addrSrc.address_line, addrSrc.city, addrSrc.state, addrSrc.postal].some((s: any) => s && String(s).trim());
  const { data: items } = await supabase.from("invoice_line_items").select("*").eq("invoice_id", inv.id).order("sort");

  // Truck Inventory (paid add-on): parts-used tracking + catalog for manual add.
  const { data: hasInventory } = await supabase.rpc("has_feature", { p_feature: "truck_inventory" });
  let invUsages: any[] = [];
  let invCatalog: any[] = [];
  if (hasInventory) {
    const { data: uRows } = await supabase.from("invoice_part_usage")
      .select("id, part_id, qty, source, confidence, confirmed, applied, part:part_catalog(description, part_number, upc, unit_cost_cents)")
      .eq("invoice_id", inv.id);
    invUsages = ((uRows as any[]) ?? []).map((u) => ({
      id: u.id, part_id: u.part_id, qty: Number(u.qty), source: u.source, confidence: u.confidence,
      confirmed: u.confirmed, applied: u.applied,
      description: u.part?.description ?? "(part)", part_number: u.part?.part_number ?? null,
      unit_cost_cents: u.part?.unit_cost_cents ?? 0,
    }));
    const { data: cRows } = await supabase.from("part_catalog")
      .select("id, description, part_number, upc, unit_cost_cents").eq("archived", false).order("description").limit(500);
    invCatalog = (cRows as any[]) ?? [];
  }
  const { data: pays } = await supabase.from("payments").select("*").eq("invoice_id", inv.id).order("paid_at", { ascending: false, nullsFirst: false }).order("created_at", { ascending: false });
  const lines = (items as any[]) ?? [];
  const payments = (pays as any[]) ?? [];
  const paid = payments.reduce((s, p) => s + Number(p.amount), 0);
  const balance = Number(inv.total) - paid;

  // Member repair discount: offer it when this invoice's customer is an active member (tech applies
  // it for repairs, skips it for new installs). Only while there's still a balance to bill.
  const { data: memRow } = inv.customer_id
    ? await supabase.from("memberships").select("repair_discount_pct, plan_name, status, created_at").eq("customer_id", inv.customer_id).in("status", ["active", "past_due", "canceling"]).order("created_at", { ascending: false }).limit(1).maybeSingle()
    : ({ data: null } as any);
  // Membership program branding + default % from the company's business setup (settings.club).
  const { data: coSettings } = await supabase.from("companies").select("settings").eq("id", (inv as any).company_id).maybeSingle();
  const clubName = (coSettings as any)?.settings?.club?.name || "Member";
  const clubPct = Number((coSettings as any)?.settings?.club?.memberDiscountPct) || 0;
  const memberPct = memRow ? (Number((memRow as any).repair_discount_pct) || clubPct || 15) : 0;

  // Templated send messages (from the tenant's saved settings, with defaults).
  const { data: inSettings } = await supabase.from("company_invoice_settings").select("*").maybeSingle();
  const { data: telName } = await supabase.from("company_telephony").select("company_name").maybeSingle();
  const company = (telName as any)?.company_name || "Your service provider";
  const vars: Record<string, string> = { customer: (inv.customer as any)?.first_name || String(inv.customer?.name || "").split(" ")[0] || "there", number: inv.number || "", total: money(inv.total), company, due: inv.due_date || "" };
  const tpl = (s: string) => String(s || "").replace(/\{(\w+)\}/g, (_: any, k: string) => (k === "link" ? "{link}" : vars[k] ?? ""));
  const emailSubject = tpl((inSettings as any)?.email_subject || "Invoice {number} from {company}");
  const emailBody = tpl((inSettings as any)?.email_body || "Hi {customer},\n\nThanks for your business! Your invoice {number} for {total} is attached as a PDF.\n\nWe appreciate you choosing {company}.\n\n— {company}");
  const smsBody = tpl((inSettings as any)?.sms_body || "Hi {customer}, your invoice {number} from {company} for {total} is ready: {link}");

  return (
    <div className="space-y-4">
      <div className="flex items-center gap-4">
        <Link href="/invoices" className="text-sm font-semibold text-brand">← Invoices &amp; Payments</Link>
        {(inv as any).job_id && <Link href={`/jobs/${(inv as any).job_id}`} className="text-sm text-slate-400 hover:text-brand">Back to job</Link>}
      </div>
      <div className="rounded-2xl bg-white p-4 shadow sm:p-6">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div className="min-w-0">
            <h1 className="text-xl font-extrabold text-brand-dark sm:text-2xl">{inv.number ? `Invoice ${inv.number}` : "(draft)"}</h1>
            <p className="customer-name text-slate-600">{inv.customer?.name}</p>
            <p className="text-sm">
              <PhoneLink phone={inv.customer?.phone} customerId={inv.customer?.id} className="text-brand" />
              {inv.customer?.phone && inv.customer?.email ? <span className="text-slate-400"> · </span> : null}
              <EmailLink email={inv.customer?.email} className="text-brand" />
            </p>
            {address && <AddressLink line1={addrSrc.address_line} city={addrSrc.city} state={addrSrc.state} postal={addrSrc.postal} className="text-sm text-brand" />}
            {fmtDate(inv.hcp_created_at) && <p className="mt-1 text-sm text-slate-500">Date: {fmtDate(inv.hcp_created_at)}{fmtDate(inv.due_date) ? ` · Due ${fmtDate(inv.due_date)}` : ""}</p>}
          </div>
          <div className="shrink-0 rounded-xl bg-slate-50 px-4 py-3 sm:bg-transparent sm:p-0 sm:text-right">
            <div className="text-sm text-slate-500">Balance due</div>
            <div className="text-2xl font-extrabold tabular-nums">{money(balance)}</div>
            <div className="text-xs text-slate-400">of {money(inv.total)} · {inv.status}</div>
          </div>
        </div>

        <InvoiceLinesEdit invoiceId={inv.id} lines={lines as any} discount={Number(inv.discount) || 0} tax={Number(inv.tax) || 0} discountLabel={(inv as any).discount_label ?? null} />

        <InvoiceParts invoiceId={inv.id} total={Number(inv.total)} initialParts={inv.parts_amount != null ? Number(inv.parts_amount) : null} initialPartsTax={inv.parts_tax != null ? Number(inv.parts_tax) : null} initialPartsMisc={inv.parts_misc != null ? Number(inv.parts_misc) : null} initialBreakdown={(inv.parts_breakdown as any) ?? null} estimatedAt={inv.parts_estimated_at ?? null} />

        {hasInventory && (
          <InvoiceInventoryUsage invoiceId={inv.id} companyId={(inv as any).company_id} initialUsages={invUsages} catalog={invCatalog} />
        )}
      </div>
      {memRow && (balance > 0.005 || (inv as any).member_discount) && (
        <MemberDiscount invoiceId={inv.id} subtotal={Number(inv.subtotal) || 0} tax={Number(inv.tax) || 0} currentDiscount={Number(inv.discount) || 0} pct={memberPct} clubName={clubName} planName={(memRow as any).plan_name || undefined} applied={!!(inv as any).member_discount} waived={!!(inv as any).member_discount_waived} isEquipment={(inv as any).is_equipment ?? false} />
      )}
      {/* key on the composed message so the send box re-initializes when totals/lines change */}
      <InvoiceSend key={`${emailBody}|${smsBody}`} invoiceId={inv.id} email={inv.customer?.email || ""} phone={inv.customer?.phone || ""} emailSubject={emailSubject} emailBody={emailBody} smsBody={smsBody} />
      <PaymentPanel invoiceId={inv.id} balance={balance} payments={payments} altDiscountPct={Number((inSettings as any)?.alt_discount_pct ?? 0)} invoiceDiscount={Number(inv.discount) || 0} discountLabel={(inv as any).discount_label ?? null} />
      <div className="rounded-2xl bg-white px-4 pb-4 pt-1 shadow sm:px-6">
        <InvoiceDeposit invoiceId={inv.id} total={Number(inv.total)} paid={paid} initialDeposit={inv.deposit_amount != null ? Number(inv.deposit_amount) : null} />
      </div>
      {isAdmin && <DeleteInvoiceButton invoiceId={inv.id} number={inv.number} />}
    </div>
  );
}
