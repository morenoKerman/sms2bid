// functions/index.js
const functions = require("firebase-functions");
const admin = require("firebase-admin");
const fetchModule = require("node-fetch");
const fetch = (...args) => fetchModule(...args);

admin.initializeApp();
const db = admin.firestore();

// Configuration keys used (set with firebase functions:config:set)
// functions.config().sms.api_url
// functions.config().sms.api_key
// functions.config().telegram.bot_token
// functions.config().telegram.channel_id
// functions.config().sendgrid.api_key
// functions.config().app.tz (e.g., "America/Paramaribo")
// functions.config().app.currency (e.g., "USD")

const APP_TZ = functions.config().app?.tz || "America/Paramaribo";
const APP_CURRENCY = functions.config().app?.currency || "USD";

function nowInTZ() {
  return new Date(new Date().toLocaleString("en-US", { timeZone: APP_TZ }));
}

function nextStartWindowAfterThreshold() {
  const local = nowInTZ();
  const today6 = new Date(local); today6.setHours(6,0,0,0);
  const start = local < today6 ? today6 : new Date(today6.getTime() + 24*3600*1000);
  const end = new Date(start); end.setHours(18,0,0,0);
  return {
    startTs: admin.firestore.Timestamp.fromDate(start),
    endTs: admin.firestore.Timestamp.fromDate(end),
  };
}

// --- Send SMS (adapt to your telecom provider)
async function sendSms(phone, message) {
  const apiUrl = functions.config().sms?.api_url;
  const apiKey = functions.config().sms?.api_key;
  if (!apiUrl || !apiKey) {
    console.log("[sendSms] config missing. Log only. Phone:", phone, "Message:", message);
    return;
  }
  // Example POST body - adapt to your provider
  await fetch(apiUrl, {
    method: "POST",
    headers: { "Content-Type": "application/json", "Authorization": `Bearer ${apiKey}` },
    body: JSON.stringify({ to: phone, message }),
  });
}

// --- Telegram
async function sendTelegram(message) {
  const token = functions.config().telegram?.bot_token;
  const chat = functions.config().telegram?.channel_id;
  if (!token || !chat) {
    console.log("[telegram] config missing. Skipping:", message);
    return;
  }
  const url = `https://api.telegram.org/bot${token}/sendMessage`;
  await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ chat_id: chat, text: message })
  });
}

// --- SendGrid email helper
async function sendEmail(to, subject, html) {
  const apiKey = functions.config().sendgrid?.api_key;
  if (!apiKey) {
    console.log("[sendEmail] SendGrid API key missing. Skipping email to:", to);
    return;
  }
  const res = await fetch("https://api.sendgrid.com/v3/mail/send", {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${apiKey}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify({
      personalizations: [{ to: [{ email: to }] }],
      from: { email: "no-reply@sms2bid.example.com", name: "SMS2Bid" },
      subject,
      content: [{ type: "text/html", value: html }]
    })
  });
  if (!res.ok) {
    const text = await res.text();
    console.error("SendGrid error:", res.status, text);
  }
}

// --- Request SMS code (callable)
exports.requestRegisterCode = functions.https.onCall(async (data, context) => {
  const uid = context.auth?.uid;
  if (!uid) throw new functions.https.HttpsError("unauthenticated", "Login required");
  const { phone, auctionId } = data || {};
  if (!phone || !auctionId) throw new functions.https.HttpsError("invalid-argument", "phone & auctionId required");

  const code = Math.floor(100000 + Math.random() * 900000).toString();
  const expiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + 5 * 60 * 1000);

  await db.collection("verificationCodes").add({
    uid, phone, auctionId, code, expiresAt, used: false, createdAt: admin.firestore.FieldValue.serverTimestamp()
  });

  await sendSms(phone, `Your SMS2Bid code for ${auctionId}: ${code} (expires in 5 min)`);
  return { success: true };
});

// --- Verify code (callable)
exports.verifyRegisterCode = functions.https.onCall(async (data, context) => {
  const uid = context.auth?.uid;
  if (!uid) throw new functions.https.HttpsError("unauthenticated", "Login required");
  const { code, auctionId } = data || {};
  if (!code || !auctionId) throw new functions.https.HttpsError("invalid-argument", "code & auctionId required");

  const now = admin.firestore.Timestamp.now();
  const q = await db.collection("verificationCodes")
    .where("uid", "==", uid)
    .where("auctionId", "==", auctionId)
    .where("used", "==", false)
    .orderBy("createdAt", "desc")
    .limit(5)
    .get();

  const match = q.docs.find(d => (d.data().code === code) && d.data().expiresAt.toMillis() > now.toMillis());
  if (!match) throw new functions.https.HttpsError("failed-precondition", "Code invalid or expired");

  await match.ref.update({ used: true });

  const auctionRef = db.collection("auctions").doc(auctionId);
  await db.runTransaction(async tx => {
    const regRef = auctionRef.collection("registrations").doc(uid);
    const regSnap = await tx.get(regRef);
    if (!regSnap.exists) {
      tx.set(regRef, { userId: uid, timestamp: admin.firestore.FieldValue.serverTimestamp() });
      tx.update(auctionRef, { registrationsCount: admin.firestore.FieldValue.increment(1) });
    }
  });

  // If threshold reached -> schedule start at 6am per rules
  const aSnap = await auctionRef.get();
  const a = aSnap.data() || {};
  const threshold = a.registrationThreshold || 0;
  const count = a.registrationsCount || 0;
  if (count >= threshold && (a.status === "pending" || !a.scheduledStartAt)) {
    const times = nextStartWindowAfterThreshold();
    await auctionRef.update({ scheduledStartAt: times.startTs, endsAt: times.endTs, status: "scheduled" });
  }

  return { success: true };
});

// --- Place bid (callable) +0.01 +10s cooldown + transaction
exports.placeBid = functions.https.onCall(async (data, context) => {
  const uid = context.auth?.uid;
  if (!uid) throw new functions.https.HttpsError("unauthenticated", "Login required");
  const { auctionId } = data || {};
  if (!auctionId) throw new functions.https.HttpsError("invalid-argument", "auctionId required");

  const aRef = db.collection("auctions").doc(auctionId);
  const now = admin.firestore.Timestamp.now();

  return await db.runTransaction(async (tx) => {
    const aSnap = await tx.get(aRef);
    if (!aSnap.exists) throw new functions.https.HttpsError("not-found", "Auction missing");
    const a = aSnap.data();
    if (a.status !== "live") throw new functions.https.HttpsError("failed-precondition", "Auction not live");

    // Enforce registration
    const regRef = aRef.collection("registrations").doc(uid);
    const regSnap = await tx.get(regRef);
    if (!regSnap.exists) throw new functions.https.HttpsError("permission-denied", "Not registered for this auction");

    // Check user cooldown (last bid)
    const lastBidSnap = await aRef.collection("bids")
      .where("userId", "==", uid)
      .orderBy("timestamp", "desc")
      .limit(1)
      .get();

    if (!lastBidSnap.empty) {
      const last = lastBidSnap.docs[0].data();
      const diff = now.toMillis() - last.timestamp.toMillis();
      if (diff < 10 * 1000) { // 10 seconds
        throw new functions.https.HttpsError("resource-exhausted", "Cooldown: wait before next bid");
      }
    }

    // Increment price by 0.01
    const newPrice = Math.round(((a.currentPrice || 0) + 0.01) * 100) / 100;
    tx.update(aRef, { currentPrice: newPrice, lastBidAt: now, lastBidder: uid });

    // Log bid
    const bidRef = aRef.collection("bids").doc();
    tx.set(bidRef, { userId: uid, amount: newPrice, timestamp: now });

    return { success: true, newPrice };
  });
});

// --- Scheduled: start scheduled auctions (runs every minute)
exports.startDueAuctions = functions.pubsub.schedule("every 1 minutes").timeZone(APP_TZ).onRun(async () => {
  const now = admin.firestore.Timestamp.now();
  const q = await db.collection("auctions")
    .where("status", "in", ["scheduled","pending"])
    .where("scheduledStartAt", "<=", now)
    .get();

  const batch = db.batch();
  q.docs.forEach(d => {
    batch.update(d.ref, {
      status: "live",
      startedAt: now
    });
    sendTelegram(`🔔 Auction started: ${d.data().title || d.id}`);
  });
  if (!q.empty) await batch.commit();
});

// --- Scheduled: end auctions at endsAt (every 5 minutes)
exports.endDueAuctions = functions.pubsub.schedule("every 5 minutes").timeZone(APP_TZ).onRun(async () => {
  const now = admin.firestore.Timestamp.now();
  const q = await db.collection("auctions").where("status", "==", "live").where("endsAt", "<=", now).get();

  for (const d of q.docs) {
    // Determine winner: highest amount (tie handled by earliest timestamp in orderBy)
    const bids = await d.ref.collection("bids").orderBy("amount", "desc").orderBy("timestamp", "asc").limit(1).get();
    let winnerUserId = null;
    let amount = null;
    if (!bids.empty) {
      winnerUserId = bids.docs[0].data().userId || null;
      amount = bids.docs[0].data().amount || null;
    }
    await d.ref.update({ status: "ended", winnerUserId });

    if (winnerUserId) {
      const title = d.data().title || "Auction";
      await sendTelegram(`🏁 Auction ended: ${title}\nWinner: ${winnerUserId} • ${APP_CURRENCY} ${amount}`);
      // Email winner if we have their email in users/{uid}
      const userSnap = await db.collection("users").doc(winnerUserId).get();
      if (userSnap.exists) {
        const user = userSnap.data();
        const email = user?.email;
        if (email) {
          await sendEmail(email, `You won ${title}`, `<p>Congratulations! You won <b>${title}</b> for ${APP_CURRENCY} ${amount}.</p><p>Pickup & Pay at pickup instructions here.</p>`);
        }
      }
    }
    // Create order for winner
    if (winnerUserId && amount != null) {
      await db.collection("orders").add({
        auctionId: d.id,
        winnerUid: winnerUserId,
        amount,
        currency: APP_CURRENCY,
        status: "pending_payment",
        paymentMethod: "pickup",
        createdAt: admin.firestore.FieldValue.serverTimestamp()
      });
    }
  }
});

// --- Admin callable: createAuction
exports.createAuction = functions.https.onCall(async (data, context) => {
  if (!context.auth || !context.auth.token || context.auth.token.isAdmin !== true) {
    throw new functions.https.HttpsError("permission-denied", "Admin only");
  }
  const { title, registrationThreshold, startingPrice } = data || {};
  if (!title || typeof registrationThreshold !== "number") throw new functions.https.HttpsError("invalid-argument", "title & registrationThreshold required");
  const docRef = await db.collection("auctions").add({
    title,
    registrationThreshold,
    registrationsCount: 0,
    status: "pending",
    currentPrice: Number(startingPrice || 0),
    createdAt: admin.firestore.FieldValue.serverTimestamp()
  });
  return { success: true, id: docRef.id };
});

// --- Admin callable: deleteAuction
exports.deleteAuction = functions.https.onCall(async (data, context) => {
  if (!context.auth || !context.auth.token || context.auth.token.isAdmin !== true) {
    throw new functions.https.HttpsError("permission-denied", "Admin only");
  }
  const { auctionId } = data || {};
  if (!auctionId) throw new functions.https.HttpsError("invalid-argument", "auctionId required");
  const aRef = db.collection("auctions").doc(auctionId);

  // Delete subcollections first
  const regs = await aRef.collection("registrations").get();
  for (const r of regs.docs) await r.ref.delete();

  const bids = await aRef.collection("bids").get();
  for (const b of bids.docs) await b.ref.delete();

  await aRef.delete();
  return { success: true };
});

// --- Admin callable: endAuctionNow (override)
exports.endAuctionNow = functions.https.onCall(async (data, context) => {
  if (!context.auth || !context.auth.token || context.auth.token.isAdmin !== true) {
    throw new functions.https.HttpsError("permission-denied", "Admin only");
  }
  const { auctionId } = data || {};
  if (!auctionId) throw new functions.https.HttpsError("invalid-argument", "auctionId required");
  const aRef = db.collection("auctions").doc(auctionId);
  const aSnap = await aRef.get();
  if (!aSnap.exists) throw new functions.https.HttpsError("not-found", "Auction not found");

  const bids = await aRef.collection("bids").orderBy("amount", "desc").orderBy("timestamp", "asc").limit(1).get();
  let winnerUid = null;
  let amount = null;
  if (!bids.empty) {
    winnerUid = bids.docs[0].data().userId;
    amount = bids.docs[0].data().amount;
  }

  await aRef.update({ status: "ended", winnerUserId: winnerUid });

  if (winnerUid) {
    await sendTelegram(`🏁 Auction ended by admin: ${aSnap.data().title || auctionId}\nWinner: ${winnerUid} • ${APP_CURRENCY} ${amount}`);
    const userSnap = await db.collection("users").doc(winnerUid).get();
    if (userSnap.exists && userSnap.data()?.email) {
      await sendEmail(userSnap.data().email, `You won ${aSnap.data().title}`, `<p>Congratulations — you won!</p>`);
    }
    await db.collection("orders").add({
      auctionId,
      winnerUid,
      amount,
      currency: APP_CURRENCY,
      status: "pending_payment",
      paymentMethod: "pickup",
      createdAt: admin.firestore.FieldValue.serverTimestamp()
    });
  } else {
    await sendTelegram(`🏁 Admin ended auction: ${aSnap.data().title || auctionId} — no bids.`);
  }

  return { success: true, winnerUid };
});
