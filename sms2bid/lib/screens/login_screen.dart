import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final email = TextEditingController();
  final pass = TextEditingController();
  final phone = TextEditingController();
  bool registering = false;
  bool loading = false;
  bool wantRegister = false;

  Future<void> _submit() async {
    setState(() { loading = true; });
    try {
      if (wantRegister) {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(email: email.text.trim(), password: pass.text);
        await FirebaseFirestore.instance.collection('users').doc(cred.user!.uid).set({
          'email': email.text.trim(),
          'phone': phone.text.trim(),
          'isAdmin': false
        }, SetOptions(merge: true));
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(email: email.text.trim(), password: pass.text);
      }
      if (mounted) Navigator.pushReplacementNamed(context, '/auctions');
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Auth error: $e')));
    } finally {
      setState(() { loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("SMS2Bid Login")),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: email, decoration: const InputDecoration(labelText: "Email")),
              const SizedBox(height: 8),
              TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: "Password")),
              if (wantRegister) TextField(controller: phone, decoration: const InputDecoration(labelText: "Phone (include +)") ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: ElevatedButton(onPressed: loading ? null : _submit, child: Text(wantRegister ? 'Register' : 'Login'))),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => setState(() => wantRegister = !wantRegister), child: Text(wantRegister ? 'Have account' : 'Create account')),
              ])
            ]),
          ),
        ),
      ),
    );
  }
}
