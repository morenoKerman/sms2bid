import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class WinnerPage extends StatelessWidget {
  final String auctionId;
  const WinnerPage({super.key, required this.auctionId});

  Future<Map<String,dynamic>?> _fetchOrder() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    final q = await FirebaseFirestore.instance.collection('orders')
      .where('auctionId', isEqualTo: auctionId)
      .where('winnerUid', isEqualTo: user.uid)
      .get();
    if (q.docs.isEmpty) return null;
    final doc = q.docs.first;
    final data = doc.data();
    data['id'] = doc.id;
    return data;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String,dynamic>?>(
      future: _fetchOrder(),
      builder: (ctx, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final order = snap.data;
        if (order == null) return const Center(child: Text("You are not the winner."));
        return Scaffold(
          appBar: AppBar(title: const Text("You won!")),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("Congratulations! You won auction ${order['auctionId']}", style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text("Amount: ${order['currency'] ?? 'USD'} ${(order['amount'] ?? 0).toString()}"),
              const SizedBox(height: 12),
              const Text("Payment method: Pay at pickup"),
              const SizedBox(height: 12),
              const Text("Pickup instructions:"),
              const Text("- Bring ID\n- Present order ID at pickup desk\n- Pay cash at pickup"),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () {
                  FirebaseFirestore.instance.collection('orders').doc(order['id']).update({
                    'status': 'confirmed',
                    'confirmedAt': FieldValue.serverTimestamp()
                  });
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Pickup confirmed")));
                },
                child: const Text("Confirm Pickup"),
              )
            ]),
          ),
        );
      },
    );
  }
}
