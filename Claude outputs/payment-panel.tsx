"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { supabaseBrowser } from "@/lib/supabase/client";

const money = (n: number) => "$" + Number(n || 0).toFixed(2);
const METHODS = [
  { k: "cash", label: "Cash", note: "record manually", live: true, icon: "💵" },
  { k: "check", label: "Check", note: "record manually", live: true, icon: "🧾" },
  { k: "card", label: "Card (in person)", note: "taken on a terminal", live: true, icon: "💳" },
  { k: "ach", label: "Bank transfer / ACH", note: "record manually", live: true, icon: "🏦" },
  { k: "zelle", label: "Zelle", note: "record manually", live: true, icon: "⚡" },
];

export default function PaymentPanel({ invoiceId, balance, payments, altDiscountPct = 0, invoiceDiscount = 0, discountLabel = null }: { invoiceId: string; balance: number; payments: any[]; altDiscountPct?: number; invoiceDiscount?: number; discountLabel?: string | null }) {
  const router = useRouter();
  const [method, setMethod] = useState<string | null>(null);
  const [amount, setAmount] = useState(balance > 0 ? balance.toFixed(2) : "0.00");
  const [reference, setReference] = useState("");
  const [applyDiscount, setApplyDiscount] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const sel = METHODS.find((m) => m.k === method);

  // The alt-method discount applies to Zelle / ACH (the lower-cost rails the customer was offered).
  const pct = Math.max(0, Math.min(50, Number(altDiscountPct) || 0));
  const discountEligible = pct > 0 && (method === "zelle" || method === "ach");
  const pctLabel = pct % 1 === 0 ? String(pct) : pct.toFixed(1);
  const discountedPay = Math.round(balance * (1 - pct / 100) * 100) / 100;

  // Turning the discount on assumes the customer settled the full balance at the discounted price.
  function pickMethod(k: string) {
    setMethod(k); setMsg(null); setApplyDiscount(false);
    setAmount(balance > 0 ? balance.toFixed(2) : "0.00");
  }
  function toggleDiscount(on: boolean) {
    setApplyDiscount(on);
    setAmount((on ? discountedPay : balance).toFixed(2));
  }

  async function sendReceipt() {
    setBusy(true); setMsg(null);
    try {
      const r = await fetch(`/api/invoices/${invoiceId}/receipt`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ force: true }) });
      const j = await r.json();
      setMsg(j?.sent ? "Receipt emailed ✓" : j?.reason === "no_email" ? "No email on file for this customer." : `Couldn't send: ${j?.reason || j?.error || "unknown"}`);
    } catch { setMsg("Network error."); }
    setBusy(false);
  }

  async function record() {
    if (!method) return;
    const amt = parseFloat(amount) || 0;
    if (amt <= 0) { setMsg("Enter an amount"); return; }
    setBusy(true); setMsg(null);
    const supabase = supabaseBrowser();
    const status = sel?.live ? "recorded" : "simulated";
    // With the discount on, the payment is the discounted amount and a companion discount credit
    // fills the remainder so the invoice closes to $0.
    const useDiscount = discountEligible && applyDiscount;
    const discountAmt = useDiscount ? Math.round((balance - amt) * 100) / 100 : 0;
    // Stamp the payment date now so it lands in reports (P&L income buckets by paid_at).
    const paidAt = new Date().toISOString();
    const rows: any[] = [{ invoice_id: invoiceId, amount: amt, method, status, reference, paid_at: paidAt }];
    if (discountAmt > 0.005) rows.push({ invoice_id: invoiceId, amount: discountAmt, method: "discount", status: "recorded", note: `${(method || "").toUpperCase()} ${pctLabel}% discount`, paid_at: paidAt });
    // Keep the real (non-discount) payment id so the server sends the right notifications for it.
    const { data: inserted, error } = await supabase.from("payments").insert(rows).select("id, method");
    if (error) { setBusy(false); setMsg(error.message); return; }
    const primary = ((inserted as any[]) || []).find((r) => r.method !== "discount") || ((inserted as any[]) || [])[0];
    const newBal = balance - amt - discountAmt;
    const nowPaid = newBal <= 0.005;
    await supabase.from("invoices").update({ status: nowPaid ? "paid" : "sent" }).eq("id", invoiceId);
    // Notify admins (always) + the customer — full receipt at $0 balance, otherwise a deposit/partial
    // confirmation — exactly like an online payment. Mock/simulated methods send nothing.
    if (sel?.live && primary?.id) {
      try { await fetch(`/api/invoices/${invoiceId}/payment-notify`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ payment_id: primary.id }) }); } catch { /* non-fatal */ }
    }
    setBusy(false); setMethod(null); setApplyDiscount(false); router.refresh();
  }

  return (
    <div className="rounded-2xl bg-white p-6 shadow">
      <h2 className="font-extrabold text-brand-dark">Collect payment</h2>
      {Number(invoiceDiscount) > 0 && (
        <div className="mt-1 flex items-center justify-between gap-3 rounded-lg bg-emerald-50 px-3 py-1.5 text-sm text-emerald-800">
          <span className="font-semibold">{discountLabel || "Discount"} applied</span>
          <span className="font-semibold tabular-nums">−{money(Number(invoiceDiscount))}</span>
        </div>
      )}
      {balance <= 0.005 ? (
        <div className="mt-2 flex flex-wrap items-center gap-3">
          <p className="font-semibold text-green-700">✓ Paid in full.</p>
          <button type="button" onClick={sendReceipt} disabled={busy}
            className="rounded-lg border border-brand px-3 py-1 text-sm font-semibold text-brand hover:bg-brand/5 disabled:opacity-60">
            {busy ? "Sending…" : "Email receipt"}
          </button>
          {msg && <span className="text-sm text-slate-600">{msg}</span>}
        </div>
      ) : (
        <>
          <p className="mt-1 text-sm text-slate-500">Record a payment taken in person. For customers to pay online by card, use <b>Email</b> or <b>Text</b> above — the invoice link lets them pay securely via Stripe.</p>
          <div className="mt-3 grid gap-2 sm:grid-cols-2">
            {METHODS.map((m) => (
              <button key={m.k} type="button" onClick={() => pickMethod(m.k)} className={`flex items-center gap-3 rounded-xl border p-3 text-left ${method === m.k ? "border-brand ring-2 ring-brand/30" : "border-slate-200 hover:border-slate-300"}`}>
                <span className="text-xl">{m.icon}</span>
                <span><span className="block font-semibold">{m.label}</span><span className="block text-xs text-slate-500">{m.note}</span></span>
                {!m.live && <span className="ml-auto rounded bg-amber-100 px-2 py-0.5 text-[10px] font-bold text-amber-700">MOCK</span>}
              </button>
            ))}
          </div>
          {method && (
            <div className="mt-4 rounded-xl border border-slate-200 p-4">
              <div className="font-semibold">{sel?.label}{!sel?.live && " (simulated)"}</div>
              {discountEligible && (
                <label className="mt-2 flex items-start gap-2 rounded-lg bg-green-50 p-3 text-sm text-green-800">
                  <input type="checkbox" checked={applyDiscount} onChange={(e) => toggleDiscount(e.target.checked)} className="mt-0.5 h-4 w-4 accent-green-600" />
                  <span>Apply {pctLabel}% {sel?.label} discount — customer pays <b>{money(discountedPay)}</b> to settle {money(balance)} in full. A {money(Math.round((balance - discountedPay) * 100) / 100)} discount credit is recorded.</span>
                </label>
              )}
              <div className="mt-2 grid grid-cols-2 gap-3">
                <label className="text-sm font-semibold">Amount<input className="w-full rounded-lg border border-slate-300 px-3 py-2" type="number" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
                <label className="text-sm font-semibold">Reference (optional)<input className="w-full rounded-lg border border-slate-300 px-3 py-2" value={reference} onChange={(e) => setReference(e.target.value)} placeholder="check #, confirmation…" /></label>
              </div>
              {msg && <p className="mt-2 text-sm text-red-600">{msg}</p>}
              <button type="button" onClick={record} disabled={busy} className="mt-3 rounded-lg bg-brand px-4 py-2 font-semibold text-white disabled:opacity-60">{busy ? "Recording…" : `Record ${money(parseFloat(amount) || 0)} payment`}</button>
            </div>
          )}
        </>
      )}
      {payments.length > 0 && (
        <div className="mt-4">
          <div className="text-sm font-semibold text-slate-600">Payments</div>
          <ul className="mt-1 divide-y text-sm">
            {payments.map((p) => (<li key={p.id} className="flex justify-between py-1"><span className={p.method === "discount" ? "text-green-700" : ""}>{p.method === "discount" ? (p.note || "Discount") : p.method}{p.status === "simulated" ? " (simulated)" : ""}{p.method !== "discount" && p.reference ? ` · ${p.reference}` : ""}</span><span className={`font-semibold ${p.method === "discount" ? "text-green-700" : ""}`}>{p.method === "discount" ? `– ${money(p.amount)}` : money(p.amount)}</span></li>))}
          </ul>
        </div>
      )}
    </div>
  );
}
