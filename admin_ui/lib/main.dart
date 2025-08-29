import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_functions/firebase_functions.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const AdminApp());
}

class AdminApp extends StatelessWidget {
  const AdminApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SMS2Bid Admin',
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const AuctionListScreen(),
    );
  }
}

class AuctionListScreen extends StatelessWidget {
  const AuctionListScreen({super.key});

  void _createAuction(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final regCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Create Auction"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: "Title")),
            TextField(controller: regCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Registration Threshold")),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              final fn = FirebaseFunctions.instance.httpsCallable('createAuction');
              await fn.call({
                "title": titleCtrl.text.trim(),
                "registrationThreshold": int.tryParse(regCtrl.text) ?? 1,
              });
              Navigator.pop(context);
            },
            child: const Text("Create"),
          ),
        ],
      ),
    );
  }

  void _deleteAuction(BuildContext context, String id) async {
    final conf = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Delete Auction"),
        content: const Text("Are you sure? This cannot be undone."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Cancel")),
          ElevatedButton(onPressed: () => Navigator.pop(context, true), style: ElevatedButton.styleFrom(backgroundColor: Colors.red), child: const Text("Delete")),
        ],
      ),
    );
    if (conf != true) return;
    final fn = FirebaseFunctions.instance.httpsCallable('deleteAuction');
    await fn.call({"auctionId": id});
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Auction deleted")));
  }

  @override
  Widget build(BuildContext context) {
    final auctions = FirebaseFirestore.instance.collection('auctions').snapshots();
    return Scaffold(
      appBar: AppBar(
        title: const Text("All Auctions"),
        actions: [
          IconButton(onPressed: () => _createAuction(context), icon: const Icon(Icons.add)),
        ],
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: auctions,
        builder: (ctx, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snap.data!.docs;
          if (docs.isEmpty) return const Center(child: Text("No auctions found"));
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (ctx, i) {
              final id = docs[i].id;
              final a = docs[i].data() as Map<String, dynamic>;
              return ListTile(
                title: Text(a['title'] ?? 'Auction'),
                subtitle: Text("Regs: ${a['registrationsCount']}/${a['registrationThreshold']} | Status: ${a['status']}"),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(icon: const Icon(Icons.play_arrow), onPressed: () async {
                    // optional: trigger start (logic controlled by scheduled functions)
                  }),
                  IconButton(icon: const Icon(Icons.delete, color: Colors.red), onPressed: () => _deleteAuction(context, id)),
                ]),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AuctionDetailScreen(auctionId: id, data: a))),
              );
            },
          );
        },
      ),
    );
  }
}

class AuctionDetailScreen extends StatelessWidget {
  final String auctionId;
  final Map<String, dynamic> data;
  const AuctionDetailScreen({super.key, required this.auctionId, required this.data});

  @override
  Widget build(BuildContext context) {
    final regs = FirebaseFirestore.instance.collection('auctions').doc(auctionId).collection('registrations').snapshots();
    return Scaffold(
      appBar: AppBar(title: Text(data['title'] ?? 'Auction Detail')),
      body: Column(
        children: [
          ListTile(
            title: Text("Threshold: ${data['registrationThreshold']}"),
            subtitle: Text("Current: ${data['registrationsCount']} | Status: ${data['status']}"),
            trailing: ElevatedButton(
              onPressed: () async {
                final fn = FirebaseFunctions.instance.httpsCallable('endAuctionNow');
                await fn.call({'auctionId': auctionId});
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Auction ended by admin")));
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child: const Text("End Now"),
            ),
          ),
          const Divider(),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: regs,
              builder: (ctx, snap) {
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final docs = snap.data!.docs;
                if (docs.isEmpty) return const Center(child: Text("No registrations yet"));
                return ListView.builder(
                  itemCount: docs.length,
                  itemBuilder: (ctx, i) {
                    final r = docs[i].data() as Map<String, dynamic>;
                    final ts = r['timestamp'];
                    final when = (ts is Timestamp) ? ts.toDate().toString() : '-';
                    return ListTile(
                      title: Text("User: ${r['userId']}"),
                      subtitle: Text("At: $when"),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
