import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_functions/firebase_functions.dart';
import 'package:flutter/material.dart';
import 'winner_page.dart';

class AuctionDetailScreen extends StatefulWidget {
  final String auctionId;
  const AuctionDetailScreen({super.key, required this.auctionId});
  @override
  State<AuctionDetailScreen> createState() => _AuctionDetailScreenState();
}

class _AuctionDetailScreenState extends State<AuctionDetailScreen> {
  bool registering = false;
  bool verifying = false;
  bool bidding = false;
  DateTime? lastBidAt;

  Future<void> _requestCode() async {
    final phoneCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Register via SMS"),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text("Enter your phone number. You will receive a code via SMS."),
          TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: "Phone number")),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              setState(() => registering = true);
              try {
                final fn = FirebaseFunctions.instance.httpsCallable('requestRegisterCode');
                await fn.call({ "phone": phoneCtrl.text.trim(), "auctionId": widget.auctionId });
                if (mounted) _verifyCodeDialog();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Error: $e")));
              } finally {
                setState(() => registering = false);
              }
            },
            child: const Text("Send Code"),
          )
        ],
      ),
    );
  }

  Future<void> _verifyCodeDialog() async {
    final codeCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Enter SMS Code"),
        content: TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: "6-digit code")),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              setState(() => verifying = true);
              try {
                final fn = FirebaseFunctions.instance.httpsCallable('verifyRegisterCode');
                await fn.call({ "code": codeCtrl.text.trim(), "auctionId": widget.auctionId });
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Registered! You can bid when auction goes live.")));
                }
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Error: $e")));
              } finally {
                setState(() => verifying = false);
              }
            },
            child: const Text("Verify"),
          )
        ],
      ),
    );
  }

  Future<void> _placeBid() async {
    if (bidding) return;
    final now = DateTime.now();
    if (lastBidAt != null) {
      final diff = now.difference(lastBidAt!).inSeconds;
      if (diff < 10) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Cooldown: wait ${10 - diff}s")));
        return;
      }
    }
    setState(() => bidding = true);
    try {
      final fn = FirebaseFunctions.instance.httpsCallable('placeBid');
      final res = await fn.call({ "auctionId": widget.auctionId });
      final newPrice = (res.data?['newPrice'] ?? 0).toString();
      setState(() => lastBidAt = DateTime.now());
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Bid placed. Current price: $newPrice")));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Error: $e")));
    } finally {
      setState(() => bidding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final aRef = FirebaseFirestore.instance.collection('auctions').doc(widget.auctionId);
    final regsRef = aRef.collection('registrations').doc(uid ?? "_");

    return Scaffold(
      appBar: AppBar(title: const Text("Auction")),
      body: StreamBuilder<DocumentSnapshot>(
        stream: aRef.snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData || !snap.data!.exists) return const Center(child: CircularProgressIndicator());
          final a = snap.data!.data() as Map<String, dynamic>;
          final title = a['title'] ?? "Auction";
          final status = a['status'] ?? "pending";
          final price = (a['currentPrice'] ?? 0.0).toStringAsFixed(2);
          final regCount = a['registrationsCount'] ?? 0;
          final threshold = a['registrationThreshold'] ?? 1;
          final pct = (threshold > 0) ? ((regCount / threshold) * 100).clamp(0, 100).toDouble() : 0.0;

          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (status == 'pending') ...[
                LinearProgressIndicator(value: pct / 100.0),
                const SizedBox(height: 4),
                Text(pct >= 100 ? "Auction starting soon" : "Registration progress: ${pct.toStringAsFixed(0)}%"),
              ],
              const SizedBox(height: 12),
              Text("Status: $status"),
              const SizedBox(height: 12),
              Text("Current Price: \$$price", style: const TextStyle(fontSize: 20)),
              const SizedBox(height: 20),
              StreamBuilder<DocumentSnapshot>(
                stream: regsRef.snapshots(),
                builder: (ctx, regSnap) {
                  final isRegistered = regSnap.hasData && regSnap.data!.exists;
                  if (!isRegistered) {
                    return ElevatedButton(
                      onPressed: registering ? null : _requestCode,
                      child: const Text("Register"),
                    );
                  }

                  final live = status == 'live';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("You are registered for this auction."),
                      const SizedBox(height: 8),
                      ElevatedButton(
                        onPressed: live && !bidding ? _placeBid : null,
                        child: live ? const Text("Bid (+0.01)") : const Text("Bid (Disabled until live)"),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              if (status == 'ended' && a['winnerUserId'] == FirebaseAuth.instance.currentUser?.uid)
                ElevatedButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WinnerPage(auctionId: widget.auctionId))),
                  child: const Text("You won — View Winner Page"),
                ),
            ]),
          );
        },
      ),
    );
  }
}
