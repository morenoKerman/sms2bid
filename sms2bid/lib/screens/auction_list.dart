import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'auction_detail.dart';

class AuctionListScreen extends StatelessWidget {
  const AuctionListScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final auctions = FirebaseFirestore.instance.collection('auctions').orderBy('createdAt', descending: true).snapshots();

    return Scaffold(
      appBar: AppBar(title: const Text("Auctions")),
      body: StreamBuilder<QuerySnapshot>(
        stream: auctions,
        builder: (ctx, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snap.data!.docs;
          if (docs.isEmpty) return const Center(child: Text("No auctions yet."));
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (ctx, i) {
              final id = docs[i].id;
              final a = docs[i].data() as Map<String, dynamic>;
              final title = a['title'] ?? 'Auction';
              final status = a['status'] ?? 'pending';
              final regCount = a['registrationsCount'] ?? 0;
              final threshold = (a['registrationThreshold'] ?? 1);
              final pct = (threshold > 0) ? ((regCount / threshold) * 100).clamp(0, 100).toDouble() : 0.0;

              return Card(
                margin: const EdgeInsets.all(12),
                child: ListTile(
                  title: Text(title),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: (pct/100.0)),
                      const SizedBox(height: 4),
                      Text(status == 'pending'
                          ? (pct >= 100 ? "Auction starting soon" : "Registration progress: ${pct.toStringAsFixed(0)}%")
                          : "Status: $status"),
                    ],
                  ),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AuctionDetailScreen(auctionId: id))),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
