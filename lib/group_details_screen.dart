import 'dart:convert';
import 'package:photo_view/photo_view.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'dart:math' as math;
import 'package:image/image.dart' as img;
import 'bluetooth_sharing_screen.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';


class GroupDetailsScreen extends StatefulWidget {
  final String groupId;
  final VoidCallback onGroupDeleted;

  const GroupDetailsScreen({
    super.key,
    required this.groupId,
    required this.onGroupDeleted,
  });

  @override
  State<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends State<GroupDetailsScreen> {
  late Box _localImagesBox;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  bool _isHiveInitialized = false;
  bool _isUploading = false;
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = "";
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true,
      enableLandmarks: true,
      performanceMode: FaceDetectorMode.accurate,
    ),
  );
  Map<String, Map<String, dynamic>> _userFaceFeatures = {};
  bool _isLoadingFaceData = false;
  String? _groupOwnerId;
  double _recognitionThreshold = 0.7;

  @override
  void initState() {
    super.initState();
    _initializeHive();
    _loadGroupData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initializeHive() async {
    try {
      await Hive.initFlutter();
      _localImagesBox = await Hive.openBox('group_${widget.groupId}_images');
      setState(() => _isHiveInitialized = true);
    } catch (e) {
      _showErrorSnackbar('Failed to initialize local storage');
    }
  }

  Future<void> _loadGroupData() async {
    setState(() => _isLoadingFaceData = true);
    try {
      final groupDoc = await _firestore.collection('groups').doc(widget.groupId).get();
      final groupData = groupDoc.data() as Map<String, dynamic>;
      _groupOwnerId = groupData['creator'] as String;
      final members = List<String>.from(groupData['members'] ?? []);

      for (final userId in members) {
        final userDoc = await _firestore.collection('users').doc(userId).get();
        if (userDoc.exists && userDoc.data()?['faceFeatures'] != null) {
          _userFaceFeatures[userId] = {
            'name': userDoc['name'] ?? 'Unknown',
            'features': userDoc['faceFeatures'],
            'isOwner': userId == _groupOwnerId,
          };
        }
      }
    } catch (e) {
      _showErrorSnackbar('Error loading group data');
    } finally {
      setState(() => _isLoadingFaceData = false);
    }
  }

  void _showFullScreenImage(BuildContext context, File imageFile, List<dynamic> tags) {
    showDialog(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            PhotoView(
              imageProvider: FileImage(imageFile),
              minScale: PhotoViewComputedScale.contained,
              maxScale: PhotoViewComputedScale.covered * 4,
              heroAttributes: PhotoViewHeroAttributes(tag: imageFile.path),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
            if (tags.isNotEmpty)
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withOpacity(0.8),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: tags.map((tag) => Chip(
                      label: Text(
                        tag.toString(),
                        style: const TextStyle(color: Colors.white),
                      ),
                      backgroundColor: tag == 'Others'
                          ? Colors.grey[600]
                          : Colors.blueAccent,
                    )).toList(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTags(List<dynamic> recognizedNames) {
    final visibleTags = recognizedNames.take(2).toList();
    final remaining = recognizedNames.length - 2;

    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 4,
            children: [
              ...visibleTags.map((name) => Chip(
                label: Text(
                  name.toString(),
                  style: const TextStyle(fontSize: 12),
                ),
                backgroundColor: name == 'Others' ? Colors.grey : Colors.blue,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              )),
              if (remaining > 0)
                Chip(
                  label: Text('+$remaining'),
                  backgroundColor: Colors.grey[600],
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      autofocus: true,
      decoration: const InputDecoration(
        hintText: "Search by user...",
        border: InputBorder.none,
        hintStyle: TextStyle(color: Colors.black),
      ),
      style: const TextStyle(color: Colors.black, fontSize: 16),
      onChanged: (value) => setState(() => _searchQuery = value.trim()),
    );
  }

  void _startWiFiSharing() async {
    final box = await Hive.openBox('group_${widget.groupId}_images');
    final allTags = box.values
        .expand((entry) => (entry['recognizedNames'] as List<dynamic>).cast<String>())
        .toSet()
        .toList();

    final currentUser = _auth.currentUser;
    final userDoc = await _firestore.collection('users').doc(currentUser?.uid).get();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => WiFiSharingScreen(
          groupId: widget.groupId,
          availableTags: allTags,
          userName: userDoc['name'] ?? 'Anonymous',
        ),
      ),
    );
  }

  Widget _buildImageGridItem(BuildContext context, dynamic mapEntry) {
    final entry = mapEntry.value;
    final imageFile = File(entry['path']);
    final recognizedNames = entry['recognizedNames'] as List<dynamic>? ?? [];
    final isOwnerPhoto = entry['userId'] == _groupOwnerId;

    return GestureDetector(
      onTap: () => _showFullScreenImage(context, imageFile, recognizedNames),
      onLongPress: () => _showDeleteDialog(context, mapEntry.key),
      child: Padding(
        padding: const EdgeInsets.all(4.0),
        child: Material(
          borderRadius: BorderRadius.circular(16),
          elevation: 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.file(
                  imageFile,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Container(
                    color: Colors.grey[200],
                    child: const Icon(Icons.error, color: Colors.red),
                  ),
                ),
                if (isOwnerPhoto)
                  const Positioned(
                    top: 8,
                    right: 8,
                    child: Icon(Icons.verified, color: Colors.blue, size: 20),
                  ),
                if (recognizedNames.isNotEmpty)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withOpacity(0.0),
                            Colors.black.withOpacity(0.7),
                          ],
                        ),
                      ),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: recognizedNames.map((name) {
                          final isOthers = name == 'Others';
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: isOthers
                                  ? Colors.grey[800]
                                  : Colors.blueAccent.withOpacity(0.9),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              name.toString(),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withOpacity(0.3),
                                    blurRadius: 2,
                                    offset: const Offset(1, 1),
                                  )
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _buildAppBar(), // This now correctly returns an AppBar (which implements PreferredSizeWidget)
      floatingActionButton: FloatingActionButton(
        onPressed: _isUploading ? null : _uploadImage,
        child: _isUploading
            ? const CircularProgressIndicator(color: Colors.white)
            : const Icon(Icons.upload),
      ),
      body: !_isHiveInitialized
          ? const Center(child: CircularProgressIndicator())
          : StreamBuilder<DocumentSnapshot>(
        stream: _firestore.collection('groups').doc(widget.groupId).snapshots(),
        builder: (context, groupSnapshot) {
          if (!groupSnapshot.hasData) return const Center(child: CircularProgressIndicator());

          final groupData = groupSnapshot.data!.data() as Map<String, dynamic>;
          final creatorId = groupData['creator'] as String;
          final members = List<String>.from(groupData['members'] ?? []);

          return Column(
            children: [
              ListTile(
                title: Text(
                  groupData['name']?.toString() ?? 'Unnamed Group',
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold),
                ),
                subtitle: Text('Group Code: ${groupData['code']}'),
                trailing: IconButton(
                  icon: const Icon(Icons.qr_code),
                  onPressed: () => _showQRCodeDialog(context, groupData['code']),
                ),
              ),
              const Divider(),
              _buildMembersSection(members, creatorId),
              const Divider(),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: _localImagesBox.listenable(),
                  builder: (context, Box box, _) {
                    final entriesMap = box.toMap();
                    final entriesList = entriesMap.entries.toList();

                    // Add the search filter here
                    final filteredEntries = _searchQuery.isEmpty
                        ? entriesList
                        : entriesList.where((mapEntry) {
                      final entry = mapEntry.value;
                      final tags = (entry['recognizedNames'] as List<dynamic>).cast<String>();
                      return tags.any((tag) => tag.toLowerCase().contains(_searchQuery.toLowerCase()));
                    }).toList();

                    return GridView.builder(
                      padding: const EdgeInsets.all(8),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1, // Perfect square
                      ),
                      itemCount: filteredEntries.length,
                      itemBuilder: (context, index) => _buildImageGridItem(context, filteredEntries[index]),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

// Update the return type to PreferredSizeWidget
  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      title: _isSearching ? _buildSearchField() : const Text('Group Details'),
      actions: [
        IconButton(
          icon: Icon(_isSearching ? Icons.clear : Icons.search),
          onPressed: () {
            setState(() {
              _isSearching = !_isSearching;
              if (!_isSearching) {
                _searchController.clear();
                _searchQuery = "";
              }
            });
          },
        ),
        // Changed from Bluetooth to WiFi
        IconButton(
          icon: const Icon(Icons.wifi),
          onPressed: _startWiFiSharing,
          tooltip: 'Share via WiFi',
        ),
      ],
    );
  }

  Widget _buildMembersSection(List<String> members, String creatorId) {
    return SizedBox(
      height: 120,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: members.length,
        itemBuilder: (context, index) => _buildMemberTile(members[index], creatorId),
      ),
    );
  }

  Widget _buildMemberTile(String userId, String creatorId) {
    return FutureBuilder<DocumentSnapshot>(
      future: _firestore.collection('users').doc(userId).get(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        final userData = snapshot.data!.data() as Map<String, dynamic>;

        return Container(
          width: 80,
          margin: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            children: [
              Stack(
                alignment: Alignment.topRight,
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundImage: userData['profileImageUrl'] != null
                        ? CachedNetworkImageProvider(userData['profileImageUrl'])
                        : const AssetImage('assets/default_profile.png') as ImageProvider,
                  ),
                  if (userId == creatorId)
                    const Icon(Icons.star, color: Colors.amber, size: 20),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                userData['name'] ?? 'Unknown',
                style: const TextStyle(fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
      },
    );
  }

  void _showQRCodeDialog(BuildContext context, String groupCode) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Group QR Code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
                data: groupCode,
                version: QrVersions.auto,
                size: 200),
            const SizedBox(height: 16),
            Text(groupCode, style: const TextStyle(fontSize: 18)),
          ],
        ),
        actions: [
          TextButton(
            child: const Text('Close'),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Future<void> _uploadImage() async {
    setState(() => _isUploading = true);
    try {
      final picker = ImagePicker();
      final pickedFile = await picker.pickImage(source: ImageSource.gallery);

      if (pickedFile != null && _localImagesBox != null) {
        final user = _auth.currentUser;
        if (user == null) return;

        final userDoc = await _firestore.collection('users').doc(user.uid).get();
        final username = userDoc.data()?['name'] ?? 'Unknown';

        final recognizedNames = await _recognizeFaces(File(pickedFile.path).path);

        final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
        final directory = await getApplicationDocumentsDirectory();
        final path = '${directory.path}/group_${widget.groupId}';

        await Directory(path).create(recursive: true);
        final savedImage = await File(pickedFile.path).copy('$path/$fileName');

        await _localImagesBox.add({
          'userId': user.uid,
          'username': username,
          'path': savedImage.path,
          'timestamp': DateTime.now().toIso8601String(),
          'recognizedNames': recognizedNames,
        });
      }
    } finally {
      setState(() => _isUploading = false);
    }
  }

  Future<List<String>> _recognizeFaces(String imagePath) async {
    try {
      var request = http.MultipartRequest(
        'POST',
        Uri.parse('http://192.168.112.7:5000/recognize_faces'),
      );

      // Add group ID
      request.fields['group_id'] = widget.groupId;

      // Add image file
      request.files.add(await http.MultipartFile.fromPath(
          'file',
          imagePath,
          filename: 'upload.jpg'
      ));

      var response = await request.send();
      var responseBody = await response.stream.bytesToString();

      if (response.statusCode == 200) {
        final data = jsonDecode(responseBody);
        return data['results'].map<String>((r) => r['name'] as String).toList();
      }
      return ['Others'];
    } catch (e) {
      print('Recognition error: $e');
      return ['Others'];
    }
  }

  Map<String, dynamic> _extractFaceFeatures(Face face, Size imageSize) {
    final Rect box = face.boundingBox;
    final List<double> featureVector = [];

    const landmarkKeys = [
      FaceLandmarkType.leftEye,
      FaceLandmarkType.rightEye,
      FaceLandmarkType.noseBase,
      FaceLandmarkType.leftMouth,
      FaceLandmarkType.rightMouth,
    ];

    for (final type in landmarkKeys) {
      final landmark = face.landmarks[type];
      if (landmark != null) {
        final x = (landmark.position.x - box.left) / box.width;
        final y = (landmark.position.y - box.top) / box.height;
        featureVector.addAll([x, y]);
      }
    }

    return {
      'vector': featureVector,
      'probabilities': {
        'smile': face.smilingProbability ?? 0,
        'leftEyeOpen': face.leftEyeOpenProbability ?? 0,
        'rightEyeOpen': face.rightEyeOpenProbability ?? 0,
      },
    };
  }

  double _compareFaceFeatures(Map<String, dynamic> a, Map<String, dynamic> b) {
    try {
      final vecA = (a['vector'] as List).cast<double>();
      final vecB = (b['vector'] as List).cast<double>();

      double dot = 0.0, normA = 0.0, normB = 0.0;
      for (int i = 0; i < vecA.length; i++) {
        dot += vecA[i] * vecB[i];
        normA += vecA[i] * vecA[i];
        normB += vecB[i] * vecB[i];
      }
      return dot / (math.sqrt(normA) * math.sqrt(normB));
    } catch (e) {
      return 0;
    }
  }

  Size _getImageSize(String path) {
    final image = img.decodeImage(File(path).readAsBytesSync())!;
    return Size(image.width.toDouble(), image.height.toDouble());
  }

  void _showDeleteDialog(BuildContext context, dynamic hiveKey) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        content: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 300,
            maxWidth: 400,
            minHeight: 100,
            maxHeight: 200,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("Are you sure you want to delete this image?"),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("Cancel"),
                  ),
                  TextButton(
                    onPressed: () {
                      _deleteImage(hiveKey);
                      Navigator.pop(context);
                    },
                    child: const Text("Delete",
                        style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteImage(dynamic hiveKey) async {
    final entry = _localImagesBox.get(hiveKey);
    if (entry == null) return;

    final imageFile = File(entry['path']);
    if (await imageFile.exists()) await imageFile.delete();

    await _localImagesBox.delete(hiveKey);
    setState(() {});
  }

  void _showErrorSnackbar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(message),
          backgroundColor: Colors.red),
    );
  }
}