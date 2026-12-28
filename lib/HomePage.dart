import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:google_fonts/google_fonts.dart';
import 'edit_profile_screen.dart';
import 'group_details_screen.dart';


class HomeScreen extends StatefulWidget {
  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final TextEditingController _groupCodeController = TextEditingController();
  final TextEditingController _groupNameController = TextEditingController();

  void _onItemTapped(int index) {
    setState(() => _selectedIndex = index);
  }

  void _showGroupOptions(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Group Options'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.group_add),
              title: Text('Join Group'),
              onTap: () {
                Navigator.pop(context);
                _showJoinDialog(context);
              },
            ),
            ListTile(
              leading: Icon(Icons.create_new_folder),
              title: Text('Create Group'),
              onTap: () {
                Navigator.pop(context);
                _showCreateDialog(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showJoinDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Join Group'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _groupCodeController,
              decoration: InputDecoration(
                labelText: 'Enter 6-digit Group Code',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
              maxLength: 6,
            ),
            SizedBox(height: 10),
            TextButton.icon(
              icon: Icon(Icons.qr_code_scanner),
              label: Text('Scan QR Code'),
              onPressed: () => _showQRScanner(context),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => _joinGroup(context),
            child: Text('Join'),
          ),
        ],
      ),
    );
  }


  Future<void> _joinGroup(BuildContext context) async {
    if (_groupCodeController.text.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Please enter a valid 6-digit code')),
      );
      return;
    }

    final user = _auth.currentUser;
    if (user == null) return;

    try {
      final groupSnapshot = await _firestore
          .collection('groups')
          .where('code', isEqualTo: _groupCodeController.text)
          .get();

      if (groupSnapshot.docs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Group not found')),
        );
        return;
      }

      final groupDoc = groupSnapshot.docs.first;
      await _firestore.collection('groups').doc(groupDoc.id).update({
        'members': FieldValue.arrayUnion([user.uid])
      });

      Navigator.pop(context);
      _groupCodeController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Successfully joined group!')),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error joining group: ${e.toString()}')),
      );
    }
  }

  Future<void> _createGroup(BuildContext context) async {
    if (_groupNameController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Please enter a group name')),
      );
      return;
    }

    final user = _auth.currentUser;
    if (user == null) return;

    try {
      final code = await _generateUniqueCode();
      await _firestore.collection('groups').add({
        'name': _groupNameController.text,
        'code': code,
        'creator': user.uid,
        'members': [user.uid],
        'createdAt': FieldValue.serverTimestamp(),
      });

      Navigator.pop(context);
      _groupNameController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Group created with code: $code')),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error creating group: ${e.toString()}')),
      );
    }
  }

  void _showGroupDetails(String groupId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => GroupDetailsScreen(
          groupId: groupId,
          onGroupDeleted: () {
            setState(() {}); // Refresh the list after deletion
          },
        ),
      ),
    );
  }

  Widget _buildGroupItem(DocumentSnapshot groupDoc) {
    final data = groupDoc.data() as Map<String, dynamic>;
    final isCreator = data['creator'] == _auth.currentUser?.uid;

    return Card(
      elevation: 4,
      margin: EdgeInsets.symmetric(vertical: 8),
      child: ListTile(
        leading: Icon(Icons.group, size: 40),
        title: Text(data['name'] ?? 'Unnamed Group',
            style: TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text('Code: ${data['code']}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(Icons.qr_code),
              onPressed: () => _showQRCodeDialog(context, data['code']),
            ),
            if (isCreator)
              IconButton(
                icon: Icon(Icons.delete, color: Colors.red),
                onPressed: () => _confirmDeleteGroup(context, groupDoc.id),
              ),
          ],
        ),
        onTap: () => _showGroupDetails(groupDoc.id),
      ),
    );
  }

  void _confirmDeleteGroup(BuildContext context, String groupId) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete Group'),
        content: Text('Are you sure you want to delete this group?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(context);
              await _firestore.collection('groups').doc(groupId).delete();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Group deleted successfully')),
              );
              setState(() {}); // Refresh the list
            },
            child: Text('Delete'),
          ),
        ],
      ),
    );
  }




  Widget _buildGroupsList() {
    final user = _auth.currentUser;
    if (user == null) return Center(child: Text('Please log in'));

    return StreamBuilder<QuerySnapshot>(
      stream: _firestore
          .collection('groups')
          .where('members', arrayContains: user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Error: ${snapshot.error}'));
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(child: CircularProgressIndicator());
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return Center(child: Text('No groups found. Create or join one!'));
        }

        return ListView.builder(
          padding: EdgeInsets.all(16),
          itemCount: snapshot.data!.docs.length,
          itemBuilder: (context, index) {
            var group = snapshot.data!.docs[index];
            return _buildGroupItem(group);
          },
        );
      },
    );
  }


  Widget _buildProfilePage() {
    return FutureBuilder<User?>(
      future: Future.value(_auth.currentUser),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error_outline, size: 50, color: Colors.red),
                  SizedBox(height: 20),
                  Text('Error loading profile:\n${snapshot.error}',
                      textAlign: TextAlign.center),
                ],
              ),
            ),
          );
        }

        if (!snapshot.hasData) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.warning_amber, size: 50, color: Colors.orange),
                  SizedBox(height: 20),
                  Text('User not authenticated',
                      style: TextStyle(fontSize: 18)),
                ],
              ),
            ),
          );
        }

        User user = snapshot.data!;
        String userId = user.uid;

        return FutureBuilder<DocumentSnapshot>(
          future: _firestore.collection('users').doc(userId).get(),
          builder: (context, userSnapshot) {
            if (userSnapshot.connectionState == ConnectionState.waiting) {
              return Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }

            if (userSnapshot.hasError) {
              return Scaffold(
                body: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.error_outline, size: 50, color: Colors.red),
                      SizedBox(height: 20),
                      Text('Error loading user data:\n${userSnapshot.error}',
                          textAlign: TextAlign.center),
                    ],
                  ),
                ),
              );
            }

            if (!userSnapshot.hasData || !userSnapshot.data!.exists) {
              return Scaffold(
                body: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.person_off, size: 50, color: Colors.grey),
                      SizedBox(height: 20),
                      Text('User data not found',
                          style: TextStyle(fontSize: 18)),
                    ],
                  ),
                ),
              );
            }

            var userData = userSnapshot.data!.data() as Map<String, dynamic>;
            String name = userData['name'] ?? 'No name';
            String email = userData['email'] ?? 'No email';
            String? profileImageUrl = userData['profileImageUrl'];

            return Scaffold(
              body: ListView(
                padding: EdgeInsets.all(20),
                children: [
                  Column(
                    children: [
                      SizedBox(height: 30),
                      CircleAvatar(
                        radius: 60,
                        backgroundColor: Colors.grey[200],
                        backgroundImage: profileImageUrl != null
                            ? NetworkImage(profileImageUrl)
                            : AssetImage('assets/default_profile.png')
                        as ImageProvider,
                        child: profileImageUrl == null
                            ? Icon(Icons.person, size: 60, color: Colors.grey)
                            : null,
                      ),
                      SizedBox(height: 25),
                      Text(
                        name,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: Colors.blueGrey[800],
                        ),
                      ),
                      SizedBox(height: 10),
                      Text(
                        email,
                        style: TextStyle(
                          fontSize: 16,
                          color: Colors.grey[600],
                          letterSpacing: 0.5,
                        ),
                      ),
                      SizedBox(height: 40),
                      Card(
                        margin: EdgeInsets.symmetric(horizontal: 20),
                        child: ListTile(
                          leading: Icon(Icons.person, color: Colors.blue),
                          title: Text('Profile Settings'),
                          trailing: Icon(Icons.chevron_right),
                          onTap: () async {
                            final result = await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => EditProfileScreen(
                                  currentName: name,
                                  currentImageUrl: profileImageUrl,
                                ),
                              ),
                            );

                            if (result == true) {
                              // Refresh profile data
                              setState(() {});
                            }
                          },
                        ),
                      ),
                      SizedBox(height: 15),
                    ],
                  ),
                ],
              ),
              bottomNavigationBar: Padding(
                padding: EdgeInsets.all(20),
                child: ElevatedButton.icon(
                  icon: Icon(Icons.logout),
                  label: Text('Log Out'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red[700],
                    foregroundColor: Colors.white,
                    padding: EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('Log Out'),
                        content: Text('Are you sure you want to log out?'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text('Log Out', style: TextStyle(color: Colors.red)),
                          ),
                        ],
                      ),
                    );

                    if (confirmed ?? false) {
                      try {
                        await _auth.signOut();
                        Navigator.pushReplacementNamed(context, '/login');
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Error signing out: ${e.toString()}'),
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }


  Widget _buildBottomNavBar() {
    return BottomNavigationBar(
      items: const [
        BottomNavigationBarItem(
          icon: Icon(Icons.home_outlined),
          label: 'Home',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.person_outlined),
          label: 'Profile',
        ),
      ],
      currentIndex: _selectedIndex,
      selectedItemColor: Colors.blue.shade800,
      unselectedItemColor: Colors.grey,
      selectedLabelStyle: GoogleFonts.poppins(fontSize: 12),
      unselectedLabelStyle: GoogleFonts.poppins(fontSize: 12),
      onTap: _onItemTapped,
    );
  }

  Widget _buildHomePage() {
    return Column(
      children: [
        Expanded(
          child: _buildGroupsList(),
        ),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: FloatingActionButton.extended(
            onPressed: () => _showGroupOptions(context),
            icon: Icon(Icons.group_add, color: Colors.white),
            label: Text('Manage Groups',
                style: GoogleFonts.poppins(
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                )),
            backgroundColor: Colors.blue.shade800,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ],
    );
  }




  void _showCreateDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Create New Group',
                style: GoogleFonts.poppins(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade800,
                ),
              ),
              SizedBox(height: 24),
              TextField(
                controller: _groupNameController,
                decoration: InputDecoration(
                  labelText: 'Group Name',
                  labelStyle: GoogleFonts.poppins(),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  prefixIcon: Icon(Icons.group),
                ),
                style: GoogleFonts.poppins(),
              ),
              SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      child: Text('Cancel',
                          style: GoogleFonts.poppins(
                            fontWeight: FontWeight.w500,
                          )),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  SizedBox(width: 16),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade800,
                        padding: EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => _createGroup(context),
                      child: Text(
                        'Create',
                        style: GoogleFonts.poppins(
                            fontWeight: FontWeight.w500,
                            color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showQRCodeDialog(BuildContext context, String groupCode) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Group Code',
                style: GoogleFonts.poppins(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 16),
              QrImageView(
                data: groupCode,
                version: QrVersions.auto,
                size: 200.0,
                eyeStyle: QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Colors.blue.shade800,
                ),
              ),
              SizedBox(height: 16),
              Text(
                groupCode,
                style: GoogleFonts.poppins(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: Colors.blue.shade800,
                ),
              ),
              SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    'Close',
                    style: GoogleFonts.poppins(
                      fontWeight: FontWeight.w500,
                      color: Colors.blue.shade800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showQRScanner(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text('Scan QR Code')),
          body: MobileScanner(
            onDetect: (BarcodeCapture barcode) {
              if (barcode.raw != null) {
                // Explicitly cast to String and handle potential errors
                final scannedData = barcode.raw! as String;
                Navigator.pop(context);
                _groupCodeController.text = scannedData;
                _showJoinDialog(context);
              }
            },
          ),
        ),
      ),
    );
  }

  Future<String> _generateUniqueCode() async {
    String code;
    do {
      code = (100000 + Random().nextInt(900000)).toString();
      final snapshot = await _firestore
          .collection('groups')
          .where('code', isEqualTo: code)
          .get();
      if (snapshot.docs.isEmpty) break;
    } while (true);
    return code;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('PhotoShare'),
        backgroundColor: Colors.blueAccent,
        actions: [
          IconButton(
            icon: Icon(Icons.refresh),
            onPressed: () => setState(() {}),
          ),
        ],
      ),
      body: _selectedIndex == 0 ? _buildHomePage() : _buildProfilePage(),
      bottomNavigationBar: BottomNavigationBar(
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home),
            label: 'Home',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
        currentIndex: _selectedIndex,
        selectedItemColor: Colors.blueAccent,
        onTap: _onItemTapped,
      ),
    );
  }
}


