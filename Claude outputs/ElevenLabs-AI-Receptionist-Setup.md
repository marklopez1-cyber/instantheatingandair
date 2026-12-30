# After-Hours AI Receptionist — ElevenLabs Setup Guide

This connects an ElevenLabs Conversational AI agent to ServiceIQ so that, **after your business hours**, calls go to a natural-voice assistant that answers questions, books & auto-assigns appointments, and escalates emergencies to your on-call tech.

ServiceIQ already has everything built. You do three things: finish the ServiceIQ settings, build the ElevenLabs agent, and point your after-hours calls at it.

---

## Step 1 — ServiceIQ settings (2 min)

In ServiceIQ: **Settings → Call routing → After-hours AI receptionist**.

1. Turn on **Send after-hours calls to the AI receptionist** and **Save** once. Saving generates your **Agent token** — reload the page to see it.
2. Set the **After-hours emergency fee** (already $145 for you) and the **On-call number** (the cell that should get an instant text when the AI takes an emergency).
3. Leave **AI agent phone number / SIP** blank for now — you'll fill it in Step 4.

Keep this screen open. It shows your **Agent token**, the five **tool URLs**, and a ready-to-paste **System prompt**.

---

## Step 2 — Create the ElevenLabs agent

1. In ElevenLabs → **Conversational AI → Agents → Create agent**.
2. **Voice**: pick a natural, warm voice (test a few — this is the voice callers hear).
3. **System prompt**: paste the prompt from the ServiceIQ settings screen (it's tailored to your company, pricing, and the $145 emergency policy).
4. **First message**: the prompt already includes the opening line; you can also set it as the agent's greeting.
5. Language: English. Keep the LLM on a fast model for low latency.

---

## Step 3 — Add the tools (server tools / webhooks)

Add these as **server tools** (a.k.a. webhooks / custom tools). For **every** tool, add a request header:

```
Authorization: Bearer <YOUR AGENT TOKEN>
```

Use `POST` and `Content-Type: application/json` for all except company info (either works). URLs are on your settings screen.

**1. company_info** — answer questions from live company facts
- URL: `…/api/ai/receptionist/company`  ·  Method: GET (or POST)
- Parameters: none

**2. check_availability** — real open appointment times
- URL: `…/api/ai/receptionist/availability`  ·  Method: POST
- Body parameters:
  - `date` *(string, optional)* — preferred day as `YYYY-MM-DD`
- Returns `slots[]` each with a `start` (ISO), `day`, and `arrival_window`. **Offer the caller a `day` + `arrival_window`, and pass the exact `start` back to book_appointment.**

**3. book_appointment** — book and auto-assign a technician
- URL: `…/api/ai/receptionist/book`  ·  Method: POST
- Body parameters:
  - `name` *(string, required)*
  - `phone` *(string, required)*
  - `address` *(string, required)* — full service address
  - `start` *(string, required)* — the exact `start` value from check_availability
  - `email` *(string, optional)*
  - `city`, `state`, `postal` *(strings, optional)*
  - `problem` *(string, optional)* — short description of the issue
- Returns a `say` string to read back to the caller (their confirmed time).

**4. emergency** — alert the on-call technician
- URL: `…/api/ai/receptionist/emergency`  ·  Method: POST
- Body parameters:
  - `name` *(string, required)*
  - `phone` *(string, required)*
  - `address` *(string, optional)*
  - `problem` *(string, required)*
- Returns a `say` string (mentions the $145 fee + that on-call will call back) — read it to the caller.

**5. (optional) post-call webhook** — a summary text to your team after each call
- In ElevenLabs → agent → **Post-call webhook**, set URL `…/api/ai/receptionist/post-call` with the same `Authorization: Bearer <token>` header.

> Tip: name the tools exactly `company_info`, `check_availability`, `book_appointment`, `emergency` so they match the system prompt.

---

## Step 4 — Connect your after-hours calls to the agent

Pick whichever ElevenLabs offers you:

- **Phone number (via Twilio):** In ElevenLabs → **Phone numbers**, import/buy a number and attach it to this agent. Copy that number into ServiceIQ → After-hours AI receptionist → **AI agent phone number**. ServiceIQ forwards after-hours calls to it.
- **SIP trunk:** If you set up SIP, paste the agent's SIP address (e.g. `sip:agent-id@sip.elevenlabs.io`) into the same **AI agent phone number / SIP** field.

Either way: **Save**. Your real business number stays on Telnyx; ServiceIQ only forwards *after-hours* calls to the agent, and rolls to voicemail if the agent can't be reached.

---

## Step 5 — Test

1. Make sure your business hours are set (Settings → Phone / Call routing) so "after hours" is correct.
2. Call your ServiceIQ number outside those hours.
3. You should hear the assistant. Try: "What are your hours?", then "I'd like to book an appointment," then an emergency ("I have no heat").
4. Check: the appointment shows on your **Schedule** (flagged as AI-booked), the customer gets the confirmation text, and an emergency texts your on-call number.

If call recording is on, these calls are also recorded and appear in your Call log.

---

## Good to know

- **Cost:** ElevenLabs conversational minutes plus telephony — roughly $0.07–0.15/minute all-in. After-hours volume is low, and the alternative is a missed call.
- **Safety rails built in:** the AI never quotes repair/install prices (defers to a person), books only real open slots, flags every booking for your morning review, and always offers a callback.
- **Turn it off** anytime with the toggle in ServiceIQ — calls go back to voicemail.
- Recording-consent and after-hours-fee disclosures are your call to make for your state; the emergency-fee line is spoken to the caller by design.
