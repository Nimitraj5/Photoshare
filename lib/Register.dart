import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;

class SignUpScreen extends StatefulWidget {
  @override
  _SignUpScreenState createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  File? _selectedImage;
  bool _isLoading = false;
  String? _imageError;
  bool _faceDetected = false;
  Map<String, dynamic>? _faceFeatures;

  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true,
      enableLandmarks: true,
      enableTracking: true,
      performanceMode: FaceDetectorMode.accurate,
    ),
  );

  static const Color primaryColor = Color(0xFF2A2D3E);
  static const Color accentColor = Color(0xFF246AFD);
  static const Color backgroundColor = Color(0xFFF8F9FD);
  static const Color errorColor = Color(0xFFE53935);

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _faceDetector.close();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (pickedFile != null) {
      setState(() {
        _selectedImage = File(pickedFile.path);
        _imageError = null;
        _faceDetected = false;
      });
      await _detectFace();
    }
  }

  Future<void> _detectFace() async {
    if (_selectedImage == null) return;

    setState(() => _isLoading = true);

    try {
      final inputImage = InputImage.fromFilePath(_selectedImage!.path);
      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        setState(() => _imageError = 'No face detected. Use a clear face photo.');
      } else if (faces.length > 1) {
        setState(() => _imageError = 'Multiple faces detected.');
      } else {
        final face = faces.first;
        _faceFeatures = _extractFaceFeatures(face);
        setState(() => _faceDetected = true);
      }
    } catch (e) {
      setState(() => _imageError = 'Face detection error: ${e.toString()}');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Map<String, dynamic> _extractFaceFeatures(Face face) {
    final imageSize = _getImageSize(_selectedImage!.path);
    final Rect box = face.boundingBox;

    const landmarkKeys = [
      FaceLandmarkType.leftEye,
      FaceLandmarkType.rightEye,
      FaceLandmarkType.noseBase,
      FaceLandmarkType.leftMouth,
      FaceLandmarkType.rightMouth,
    ];

    final List<double> featureVector = [];
    for (final type in landmarkKeys) {
      final landmark = face.landmarks[type];
      if (landmark != null) {
        // Correct way to access coordinates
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

  Size _getImageSize(String path) {
    final image = img.decodeImage(File(path).readAsBytesSync())!;
    return Size(image.width.toDouble(), image.height.toDouble());
  }

  Future<void> _signUp() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedImage == null) {
      setState(() => _imageError = 'Profile image required');
      return;
    }

    setState(() => _isLoading = true);

    try {
      // Create Firebase user
      final userCredential = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text.trim(),
      );

      // Upload profile image
      final storageRef = FirebaseStorage.instance
          .ref()
          .child('profile_pictures/${userCredential.user!.uid}.jpg');
      await storageRef.putFile(_selectedImage!);
      final imageUrl = await storageRef.getDownloadURL();

      // Create user document
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userCredential.user!.uid)
          .set({
        'name': _nameController.text.trim(),
        'email': _emailController.text.trim(),
        'profileImageUrl': imageUrl,
        'face_registered': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

      // Send to face recognition server - CORRECTED VERSION
      var request = http.MultipartRequest(
        'POST',
        Uri.parse('http://192.168.112.7:5000/register_face'),
      );

      // Add form fields FIRST
      request.fields['uid'] = userCredential.user!.uid;  // Match server's expected field name

      // Add file with CORRECT FIELD NAME
      request.files.add(
          await http.MultipartFile.fromPath(
            'file',  // Must match server's expected file field name
            _selectedImage!.path,
            filename: 'profile.jpg',
          )
      );

      // Optional: Add headers if needed
      // request.headers['Authorization'] = 'Bearer your-real-token';

      var response = await request.send();
      var responseBody = await response.stream.bytesToString();

      if (response.statusCode != 200) {
        throw Exception('Face registration failed: $responseBody');
      }

      // Update registration status
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userCredential.user!.uid)
          .update({'face_registered': true});

      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sign-up successful!', style: _poppinsText()),
          backgroundColor: accentColor,
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: ${e.toString()}', style: _poppinsText()),
          backgroundColor: errorColor,
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  TextStyle _poppinsText({double size = 14, Color color = Colors.white}) {
    return GoogleFonts.poppins(fontSize: size, color: color);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Create Account',
          style: _poppinsText(size: 18, color: primaryColor),
        ),
        backgroundColor: backgroundColor,
      ),
      backgroundColor: backgroundColor,
      body: SingleChildScrollView(
        padding: EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              _buildImageUploadSection(),
              SizedBox(height: 24),
              _buildInputField(_nameController, 'Full Name', Icons.person),
              SizedBox(height: 16),
              _buildInputField(
                _emailController,
                'Email',
                Icons.email,
                validator: _validateEmail,
              ),
              SizedBox(height: 16),
              _buildPasswordField(_passwordController, 'Password'),
              SizedBox(height: 16),
              _buildPasswordField(
                _confirmPasswordController,
                'Confirm Password',
                validator: _validateConfirmPassword,
              ),
              SizedBox(height: 32),
              _buildSignUpButton(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImageUploadSection() {
    return Column(
      children: [
        GestureDetector(
          onTap: _pickImage,
          child: Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: _faceDetected ? Colors.green : accentColor,
                width: 2,
              ),
            ),
            child: _selectedImage != null
                ? ClipOval(child: Image.file(_selectedImage!, fit: BoxFit.cover))
                : Icon(Icons.add_a_photo, size: 40, color: primaryColor),
          ),
        ),
        if (_imageError != null)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(_imageError!,
                style: _poppinsText(size: 12, color: errorColor)),
          ),
      ],
    );
  }

  Widget _buildInputField(TextEditingController controller, String label, IconData icon,
      {String? Function(String?)? validator}) {
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: primaryColor),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      validator: validator,
    );
  }
  String? _validateConfirmPassword(String? value) {
    if (value != _passwordController.text) return 'Passwords must match';
    return null;
  }
  String? _validateEmail(String? value) {
    if (value == null || !RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$').hasMatch(value)) {
      return 'Enter valid email';
    }
    return null;
  }

  Widget _buildPasswordField(TextEditingController controller, String label,
      {String? Function(String?)? validator}) {
    return TextFormField(
      controller: controller,
      obscureText: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(Icons.lock, color: primaryColor),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      validator: validator ?? (v) => v!.length >= 6 ? null : 'Minimum 6 characters',
    );
  }

  Widget _buildSignUpButton() {
    return ElevatedButton(
      onPressed: _isLoading ? null : _signUp,
      style: ElevatedButton.styleFrom(
        backgroundColor: accentColor,
        padding: EdgeInsets.symmetric(vertical: 16),
      ),
      child: _isLoading
          ? CircularProgressIndicator(color: Colors.white)
          : Text('Create Account', style: _poppinsText(size: 16)),
    );
  }
  }