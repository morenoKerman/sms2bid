import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'screens/login_screen.dart';
import 'screens/auction_list.dart';
import 'screens/winner_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const SMS2BidApp());
}

class SMS2BidApp extends StatelessWidget {
  const SMS2BidApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "SMS2Bid",
      theme: ThemeData(primarySwatch: Colors.blue),
      initialRoute: "/login",
      routes: {
        "/login": (_) => const LoginScreen(),
        "/auctions": (_) => const AuctionListScreen(),
      },
      onGenerateRoute: (settings) {
        if (settings.name == '/winner') {
          final auctionId = settings.arguments as String;
          return MaterialPageRoute(builder: (_) => WinnerPage(auctionId: auctionId));
        }
        return null;
      },
    );
  }
}
