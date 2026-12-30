import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { money } from "@/lib/format";
import { PhoneLink, EmailLink, AddressLink } from "@/components/contact-links";
import { getEmployeesRanked } from "@/lib/employees";
import { fmtDateTime } from "@/lib/tz";
import { getCompanyTz } from "@/lib/company-tz";
import JobEdit from "@/components/job-edit";
import JobCommHistory from "@/components/job-comm-history";
import JobServicesEdit from "@/components/job-services-edit";
import InvoiceJobButton from "@/components/invoice-job-button";
import JobDiscounts from "@/components/job-discounts";
import JobFinishButton from "@/components/job-finish-button";
import SendReviewButton from "@/components/send-review-button";
import EnrouteButton from "@/components/enroute-button";
import MembershipEnroll from "@/components/membership-enroll";
import DeleteJobButton from "@/components/delete-job-button";
import JobStreetView from "@/components/job-street-view";
import LocationNotes from "@/components/location-notes";
import CancelJobButton from "@/components/cancel-job-button";
import JobPhotos from "@/components/job-photos";
import JobCommissionToggle from "@/components/job-commission-toggle";
import { supabaseAdmin } from "@/lib/supabase/admin";
import { rentcastLookup, type PropertyInsights } from "@/lib/property-data";

export const dynamic = "force-dynamic";

export default async function JobDetail({ params, searchParams }: { params: { id: string }; searchParams?: { from?: string } }) {
  const supabase = supabaseServer();
  const tz = await getCompanyTz();
  const dt = (d: any) => (d ? fmtDateTime(d, tz) : "—");
  // Return link: back to the exact schedule day/week the tech opened this job from (only trust an
  // internal /schedule path), else the default schedule.
  const fromParam = typeof searchParams?.from === "string" ? searchParams.from : "";
  // Return to wherever the job was opened from — the Jobs list or the Schedule — defaulting to Schedule.
  const backHref = fromParam.startsWith("/jobs") ? fromParam : (fromParam.startsWith("/schedule") ? fromParam : "/schedule");
  const backLabel = backHref.startsWith("/jobs") ? "Jobs" : "Schedule";
  const { data: { user } } = await supabase.auth.getUser();
  const { data: me } = user ? await supabase.from("profiles").select("role").eq("id", user.id).single() : ({ data: null } as any);
  const isAdmin = ["admin", "owner"].includes((me?.role as string) ?? "");
  const { data: job } = await supabase
    .from("jobs")
    .select("*, customer:customers(id,name,phone,email,address_line,city,state,postal,lat,lng,access_notes)")
    .eq("id", params.id).single();
  if (!job) notFound();
  let prop: any = null;
  if (job.property_id) { const { data } = await supabase.from("properties").select("id,address_line,city,state,postal,lat,lng,access_notes").eq("id", job.property_id).maybeSingle(); prop = data; }
  // Location access notes live on the property when the job has one, otherwise on the customer.
  const noteAnchor = prop?.id
    ? { kind: "property" as const, id: prop.id, initial: (prop as any).access_notes ?? null }
    : (job.customer?.id ? { kind: "customer" as const, id: job.customer.id, initial: (job.customer as any).access_notes ?? null } : null);
  const addrSrc = prop || job.customer || {};
  const svQuery = [addrSrc.address_line, addrSrc.city, addrSrc.state, addrSrc.postal].filter(Boolean).join(", ");

  // Property insights (square footage + estimated value). Cached per address on the property/customer
  // record and looked up via RentCast when RENTCAST_API_KEY is configured. A cache row counts only
  // when it actually has data — an empty result (RentCast had no match, or the key/plan rejected the
  // call) is retried after a cooldown rather than cached forever, so a bad key at first doesn't
  // permanently poison the address.
  const RENTCAST_RETRY_MS = 7 * 24 * 3600 * 1000; // re-check empty addresses weekly
  let insights: PropertyInsights | null = null;
  if (svQuery && process.env.RENTCAST_API_KEY) {
    const admin = supabaseAdmin();
    const tbl = job.property_id ? "properties" : "customers";
    const idv = job.property_id || job.customer?.id;
    if (idv) {
      const { data: cached } = await admin.from(tbl).select("sqft,home_value,beds,baths,year_built,property_data_at").eq("id", idv).maybeSingle();
      const c = cached as any;
      const cachedHasData = c && (c.sqft != null || c.home_value != null || c.beds != null || c.baths != null || c.year_built != null);
      const checkedRecently = c?.property_data_at && (Date.now() - Date.parse(c.property_data_at) < RENTCAST_RETRY_MS);
      if (cachedHasData) {
        insights = { sqft: c.sqft, value: c.home_value, beds: c.beds, baths: c.baths, yearBuilt: c.year_built };
      } else if (checkedRecently) {
        insights = null; // recently checked, still nothing — don't hammer the API again yet
      } else {
        const fresh = await rentcastLookup(svQuery);
        insights = fresh;
        await admin.from(tbl).update({
          sqft: fresh?.sqft ?? null, home_value: fresh?.value ?? null, beds: fresh?.beds ?? null,
          baths: fresh?.baths ?? null, year_built: fresh?.yearBuilt ?? null, property_data_at: new Date().toISOString(),
        }).eq("id", idv);
      }
    }
  }
  const hasInsights = !!insights && (insights.value != null || insights.sqft != null || insights.beds != null || insights.yearBuilt != null);

  const { data: sl } = await supabase.from("service_lines").select("*").eq("parent_type", "job").eq("parent_id", job.id).order("sort");
  const emps = await getEmployeesRanked(supabase);
  const lines = (sl as any[]) ?? [];
  const { data: jobPhotos } = await supabase.from("job_photos").select("id,url,path,caption,include_in_invoice,created_at").eq("job_id", job.id).order("sort").order("created_at");

  // Billing summary: payments applied to this job (via its invoice(s)) and the remaining balance.
  // Once a job is invoiced, the INVOICE is the source of truth for what's owed and for the subtotal/
  // discount breakdown — job.total is only a pre-invoice estimate and can differ from the billed
  // amount (e.g. a discount recorded on the job but applied on the invoice), which would otherwise
  // show a phantom balance on a fully paid invoice.
  const { data: jobInvoices } = await supabase.from("invoices").select("id,total,subtotal,discount,discount_label,tax,member_discount,member_discount_waived,is_equipment").eq("job_id", job.id);
  const invRows = (jobInvoices as any[]) ?? [];
  const invIds = invRows.map((i) => i.id);
  const hasInvoice = invIds.length > 0;
  let paidReal = 0, discountApplied = 0;
  if (invIds.length) {
    const { data: pays } = await supabase.from("payments").select("amount,method").in("invoice_id", invIds);
    for (const p of ((pays as any[]) ?? [])) {
      if (p.method === "discount") discountApplied += Number(p.amount) || 0;
      else paidReal += Number(p.amount) || 0;
    }
  }
  const invoiceTotal = invRows.reduce((s, i) => s + (Number(i.total) || 0), 0);
  const invoiceSubtotal = invRows.reduce((s, i) => s + (Number(i.subtotal) || 0), 0);
  const invoiceDiscount = invRows.reduce((s, i) => s + (Number(i.discount) || 0), 0);
  const invoiceDiscountLabel = invRows.find((i) => i.discount_label)?.discount_label || "Discount";

  // Billed amount = the invoice total once invoiced; else the job's own estimated total.
  const billAmount = hasInvoice ? invoiceTotal : (job.total != null ? Number(job.total) : 0);
  const balance = Math.max(billAmount - paidReal - discountApplied, 0);
  const paidInFull = hasInvoice && balance <= 0.005;

  // Subtotal/discount breakdown shown above the total — from the invoice when invoiced, else the job.
  const jobDiscount = hasInvoice ? Math.max(invoiceDiscount, 0) : Math.max(Number((job as any).discount) || 0, 0);
  const jobDiscountLabel = hasInvoice ? invoiceDiscountLabel : ((job as any).discount_label || "Discount");
  const jobSubtotal = hasInvoice ? (invoiceSubtotal || billAmount + jobDiscount) : billAmount + jobDiscount;

  // Company discount catalog (Senior, Military, …) so the tech can apply one on-site.
  const primaryInv = invRows[0] || null;
  const { data: companyRow } = await supabase.from("companies").select("settings").eq("id", (job as any).company_id).maybeSingle();
  const companyDiscounts = Array.isArray((companyRow as any)?.settings?.discounts) ? (companyRow as any).settings.discounts : [];
  const clubName = (companyRow as any)?.settings?.club?.name || "Member";
  const clubPct = Number((companyRow as any)?.settings?.club?.memberDiscountPct) || 0;

  // Membership selling right from the job (where techs actually are on-site).
  let plansData: any[] = []; let currentMembership: any = null; let companyName = "your service provider";
  if (job.customer?.id) {
    const [{ data: pd }, { data: md }, { data: tn }] = await Promise.all([
      supabase.from("service_plans").select("id,name,tier,billing_interval,price,benefits,repair_discount_pct").eq("active", true).order("sort"),
      supabase.from("memberships").select("id,plan_name,price,billing_interval,status,current_period_end,repair_discount_pct,created_at").eq("customer_id", job.customer.id).order("created_at", { ascending: false }),
      supabase.from("company_telephony").select("company_name").maybeSingle(),
    ]);
    plansData = (pd as any[]) ?? [];
    const mems = (md as any[]) ?? [];
    currentMembership = mems.find((m) => ["active", "canceling", "past_due"].includes(m.status)) || mems.find((m) => m.status === "pending") || null;
    companyName = (tn as any)?.company_name || companyName;
  }
  // Member repair discount (active member) vs the potential savings we can pitch to a non-member.
  const isMember = currentMembership && ["active", "canceling", "past_due"].includes(currentMembership.status);
  const memberPct = isMember ? (Number(currentMembership.repair_discount_pct) || 15) : 0;
  const memberSavings = isMember ? Math.round(billAmount * (memberPct / 100) * 100) / 100 : 0;
  const pitchPct = plansData.reduce((mx, p) => Math.max(mx, Number(p.repair_discount_pct) || 0), 0) || 15;
  const pitchSavings = Math.round(billAmount * (pitchPct / 100) * 100) / 100;
  const savingsHint = !isMember && plansData.length > 0 && billAmount > 0
    ? `Enroll today and save about ${money(pitchSavings)} on this repair (${pitchPct}% member discount).`
    : undefined;
  // Club (membership) discount surfaced on the Discounts card — auto-applied on the invoice for active members.
  const jobClub = isMember ? {
    name: clubName,
    pct: memberPct || clubPct || 15,
    isMember: true,
    applied: !!(primaryInv as any)?.member_discount,
    waived: !!(primaryInv as any)?.member_discount_waived,
    isEquipment: !!(primaryInv as any)?.is_equipment,
    amount: (primaryInv as any)?.member_discount ? (Number((primaryInv as any)?.discount) || 0) : 0,
  } : null;

  const techs = (job.assigned || "").split(",").map((s: string) => s.trim()).filter(Boolean);
  // Assignment tokens are login emails (new) or names (legacy) — resolve either to a name + color.
  const _norm = (s: string) => (s || "").trim().toLowerCase().replace(/[._\-]+/g, " ").replace(/\s+/g, " ").trim();
  const _techInfo = new Map<string, { name: string; color: string }>();
  for (const e of ((emps as any[]) ?? [])) {
    const info = { name: e.name, color: e.color || "#64748b" };
    _techInfo.set(String(e.id).toLowerCase(), info);
    _techInfo.set(_norm(e.name), info);
    _techInfo.set(_norm(e.id), info);
  }
  const resolveTech = (t: string) => _techInfo.get((t || "").toLowerCase()) || _techInfo.get(_norm(t)) || { name: t, color: "#64748b" };

  return (
    <div className="max-w-3xl space-y-4">
      <Link href={backHref} className="text-sm text-brand">← {backLabel}</Link>

      {(svQuery || hasInsights) && <JobStreetView query={svQuery} lat={(addrSrc as any).lat} lng={(addrSrc as any).lng} insights={hasInsights ? insights : null} />}

      <div className="rounded-2xl bg-white p-4 shadow sm:p-6">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div className="min-w-0">
            <h1 className="text-xl font-extrabold text-brand-dark sm:text-2xl">{job.name || job.number || "Job"}</h1>
            {job.customer && <Link href={`/customers/${job.customer.id}`} className="block text-brand hover:underline">{job.customer.name}</Link>}
            {isMember && <span className="mt-1 inline-flex items-center gap-1 rounded-full bg-emerald-100 px-2 py-0.5 text-xs font-semibold text-emerald-800">★ Member{currentMembership?.plan_name ? ` — ${currentMembership.plan_name}` : ""}{memberPct ? ` · ${memberPct}% off repairs` : ""}</span>}
            <p className="text-sm">
              <PhoneLink phone={job.customer?.phone} customerId={job.customer?.id} className="text-brand" />
              {job.customer?.phone && job.customer?.email ? <span className="text-slate-400"> · </span> : null}
              <EmailLink email={job.customer?.email} className="text-brand" />
            </p>
            <AddressLink line1={addrSrc.address_line} city={addrSrc.city} state={addrSrc.state} postal={addrSrc.postal} className="text-sm text-brand" />
          </div>
          <div className="shrink-0 sm:text-right">
            <span className="rounded-full bg-slate-100 px-3 py-1 text-sm font-semibold text-slate-700">{job.status || "—"}</span>
            {isMember && <div className="mt-1 text-xs font-semibold text-emerald-600">★ Member · {memberPct}% off repairs{memberSavings > 0 ? ` (save ${money(memberSavings)})` : ""}</div>}
            {(job.total != null || hasInvoice) && (
              <div className="mt-2">
                {jobDiscount > 0.005 && (
                  <dl className="mb-1 space-y-0.5 text-sm">
                    <div className="flex justify-between gap-4 sm:justify-end"><dt className="text-slate-500">Subtotal</dt><dd className="tabular-nums text-slate-600">{money(jobSubtotal)}</dd></div>
                    <div className="flex justify-between gap-4 sm:justify-end"><dt className="text-green-700">{jobDiscountLabel}</dt><dd className="tabular-nums font-semibold text-green-700">−{money(jobDiscount)}</dd></div>
                  </dl>
                )}
                <div className="text-lg font-extrabold tabular-nums text-brand-dark">{money(billAmount)}</div>
                {hasInvoice && (
                  <dl className="mt-1 space-y-0.5 text-sm">
                    <div className="flex justify-between gap-4 sm:justify-end"><dt className="text-slate-500">Paid</dt><dd className="font-semibold tabular-nums text-green-700">{money(paidReal)}</dd></div>
                    {discountApplied > 0.005 && (
                      <div className="flex justify-between gap-4 sm:justify-end"><dt className="text-slate-500">Discount</dt><dd className="font-semibold tabular-nums text-green-700">{money(discountApplied)}</dd></div>
                    )}
                    <div className="flex justify-between gap-4 sm:justify-end"><dt className="text-slate-500">Balance</dt><dd className={`font-semibold tabular-nums ${paidInFull ? "text-green-700" : "text-brand-dark"}`}>{paidInFull ? "Paid ✓" : money(balance)}</dd></div>
                  </dl>
                )}
              </div>
            )}
          </div>
        </div>

        {noteAnchor && <div className="mt-4"><LocationNotes kind={noteAnchor.kind} id={noteAnchor.id} address={svQuery} initialNotes={noteAnchor.initial} /></div>}

        <dl className="mt-4 grid grid-cols-2 gap-x-4 gap-y-2 border-t pt-4 text-sm sm:grid-cols-3">
          <div><dt className="text-xs uppercase text-slate-400">Scheduled start</dt><dd>{dt(job.scheduled_start)}</dd></div>
          <div><dt className="text-xs uppercase text-slate-400">Scheduled end</dt><dd>{dt(job.scheduled_end)}</dd></div>
          <div><dt className="text-xs uppercase text-slate-400">Job #</dt><dd>{job.number || "—"}</dd></div>
        </dl>
        <div className="mt-3">
          <dt className="text-xs uppercase text-slate-400">Technicians</dt>
          <dd className="mt-1 flex flex-wrap gap-1">
            {techs.length === 0 ? <span className="text-sm text-slate-400">Unassigned</span> : techs.map((t: string) => { const info = resolveTech(t); return (
              <span key={t} className="rounded-full px-2 py-0.5 text-xs font-medium text-white" style={{ backgroundColor: info.color }}>{info.name}</span>
            ); })}
          </dd>
        </div>

        <div className="mt-4 border-t pt-4">
          <JobEdit job={job} employees={(emps as any) ?? []} />
        </div>
      </div>

      <JobDiscounts
        discounts={companyDiscounts}
        jobId={job.id}
        jobBase={job.total != null ? Number(job.total) : 0}
        hasInvoice={hasInvoice}
        invoiceId={(primaryInv as any)?.id ?? null}
        invoiceSubtotal={Number((primaryInv as any)?.subtotal) || 0}
        invoiceTax={Number((primaryInv as any)?.tax) || 0}
        currentDiscount={jobDiscount}
        currentLabel={jobDiscountLabel}
        club={jobClub}
      />

      {job.customer?.phone && !["completed", "complete unrated"].includes(String(job.status || "").toLowerCase()) && (
        <EnrouteButton jobId={job.id} />
      )}

      {/* Commission-exempt toggle hidden per request. The setting still works via DB; re-enable by restoring this line.
      {isAdmin && <JobCommissionToggle jobId={job.id} initialExempt={!!(job as any).commission_exempt} />} */}

      {job.customer?.id && (
        <MembershipEnroll customerId={job.customer.id} companyName={companyName} plans={plansData} current={currentMembership} isAdmin={isAdmin} cta="Offer service plan" savingsHint={savingsHint} />
      )}

      {job.description && (
        <section className="rounded-2xl bg-white p-4 shadow sm:p-6">
          <h2 className="mb-2 font-extrabold text-brand-dark">Description</h2>
          <p className="whitespace-pre-wrap text-sm text-slate-700">{job.description}</p>
        </section>
      )}

      <section className="rounded-2xl bg-white p-4 shadow sm:p-6">
        {/* Service items + totals are editable by any company member (technicians included). */}
        <JobServicesEdit jobId={job.id} lines={lines as any} canEdit={true} />
      </section>

      <JobPhotos jobId={job.id} companyId={job.company_id} initial={(jobPhotos as any[]) ?? []} />

      <JobCommHistory customerId={job.customer?.id ?? null} />

      <JobFinishButton jobId={job.id} status={job.status} completedLabel={job.completed_at ? dt(job.completed_at) : null} />

      {/* Completed but the customer was never notified (notify unchecked, all sends failed, or an
          already-completed re-save that skipped the trigger): surface a one-tap review request. */}
      {["completed", "complete unrated"].includes(String(job.status || "").toLowerCase())
        && !(job as any).completion_notified_at
        && (job.customer?.phone || job.customer?.email) && (
        <SendReviewButton jobId={job.id} customerName={job.customer?.name ?? null} />
      )}

      {/* Technicians can invoice & collect payment on-site; deleting a job stays admin-only. */}
      <InvoiceJobButton jobId={job.id} />

      {!["completed", "complete unrated", "canceled"].includes(String(job.status || "").toLowerCase()) && (
        <CancelJobButton jobId={job.id} name={job.name || job.number || "this appointment"} />
      )}

      {isAdmin && <DeleteJobButton jobId={job.id} name={job.name || job.number || "this job"} />}
    </div>
  );
}
