import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';

class WiFiSharingScreen extends StatefulWidget {
  final String groupId;
  final List<String> availableTags;
  final String userName;

  const WiFiSharingScreen({
    super.key,
    required this.groupId,
    required this.availableTags,
    required this.userName,
  });

  @override
  State<WiFiSharingScreen> createState() => _WiFiSharingScreenState();
}

class _WiFiSharingScreenState extends State<WiFiSharingScreen> {
  static const int _serverPort = 8080;
  static const int _discoveryPort = 5353;
  static const int _fileTransferPort = 5354;
  static const String _discoveryMessage = 'PHOTOSHAR_DISCOVERY';

  final NetworkInfo _networkInfo = NetworkInfo();
  final List<NetworkDevice> _discoveredDevices = [];

  HttpServer? _server;
  HttpServer? _receiveServer;
  RawDatagramSocket? _udpSocket;
  RawDatagramSocket? _discoverySocket;
  StreamSubscription? _discoverySubscription;

  bool _isServing = false;
  bool _isSending = true;
  bool _isDiscoverable = false;
  bool _isScanning = false;
  String? _localIp;
  Set<String> _selectedTags = {};

  @override
  void dispose() {
    _stopServer();
    _receiveServer?.close();
    _discoverySocket?.close();
    _discoverySubscription?.cancel();
    super.dispose();
  }

  Future<String?> _getLocalIp() async {
    _localIp ??= await _networkInfo.getWifiIP();
    return _localIp;
  }

  Future<void> _startServer() async {
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, _serverPort);
      _server!.listen(_handleRequest);

      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _discoveryPort);
      _udpSocket!.listen(_handleUdpDatagram);

      setState(() => _isServing = true);
    } catch (e) {
      _showError('Server start failed: $e');
    }
  }

  void _handleRequest(HttpRequest request) async {
    try {
      if (request.method == 'GET' && request.uri.path == '/list') {
        final box = Hive.box('photos');
        final photos = box.values.where((p) => _selectedTags.contains(p['tag']));
        request.response
          ..write(jsonEncode(photos))
          ..close();
      } else if (request.method == 'GET' && request.uri.path == '/download') {
        final filename = request.uri.queryParameters['file'];
        final file = File('path/to/files/$filename');
        await request.response.addStream(file.openRead());
      }
    } catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.close();
    }
  }

  void _handleUdpDatagram(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      final datagram = _udpSocket!.receive();
      if (datagram != null) {
        final message = String.fromCharCodes(datagram.data);
        if (message == 'DISCOVER') {
          final response = jsonEncode({
            'name': widget.userName,
            'ip': datagram.address.address,
            'port': _serverPort,
            'tags': _selectedTags.toList()
          });
          _udpSocket!.send(
            utf8.encode(response),
            datagram.address,
            _discoveryPort,
          );
        } else {
          try {
            final device = NetworkDevice.fromJson(jsonDecode(message));
            if (!_discoveredDevices.any((d) => d.ip == device.ip)) {
              setState(() => _discoveredDevices.add(device));
            }
          } catch (e) {
            print('Error parsing device info: $e');
          }
        }
      }
    }
  }

  void _toggleDiscoverability(bool value) async {
    setState(() => _isDiscoverable = value);
    if (value) {
      await _startReceivingServer();
      _startAdvertising();
    } else {
      await _stopReceivingServer();
    }
  }

  Future<void> _startReceivingServer() async {
    try {
      _receiveServer = await HttpServer.bind(InternetAddress.anyIPv4, _fileTransferPort);
      _receiveServer!.listen((request) async {
        if (request.method == 'POST' && request.uri.path == '/upload') {
          await _handleFileUpload(request);
        }
      });
    } catch (e) {
      _showError('Receiver setup failed: $e');
    }
  }

  Future<void> _handleFileUpload(HttpRequest request) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final fileName = request.headers.value('filename') ?? 'received_${DateTime.now().millisecondsSinceEpoch}';
      final filePath = '${directory.path}/Photoshar/Received/$fileName';

      await File(filePath).create(recursive: true);
      await request.fold<File>(
        File(filePath),
            (file, data) => file..writeAsBytesSync(data, mode: FileMode.append),
      );

      request.response
        ..statusCode = HttpStatus.ok
        ..write('File received')
        ..close();
    } catch (e) {
      request.response
        ..statusCode = HttpStatus.internalServerError
        ..write('Error: ${e.toString()}')
        ..close();
    }
  }

  void _startAdvertising() async {
    final ip = await _getLocalIp();
    if (ip == null) return;

    _discoverySocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _discoverySubscription = Stream.periodic(const Duration(seconds: 2)).listen((_) {
      final message = 'PHOTOSHAR_RESPONSE|${widget.userName}|$_fileTransferPort';
      _discoverySocket!.send(
        utf8.encode(message),
        InternetAddress('255.255.255.255'),
        _discoveryPort,
      );
    });
  }

  Future<void> _stopReceivingServer() async {
    await _receiveServer?.close();
    _discoverySubscription?.cancel();
    _receiveServer = null;
  }

  void _startScanning() async {
    setState(() {
      _isScanning = true;
      _discoveredDevices.clear();
    });

    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _discoveryPort);
      socket.broadcastEnabled = true;

      final request = utf8.encode(_discoveryMessage);
      socket.send(request, InternetAddress('255.255.255.255'), _discoveryPort);

      socket.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket.receive();
          if (datagram != null) {
            final response = utf8.decode(datagram.data);
            if (response.startsWith('PHOTOSHAR_RESPONSE')) {
              final parts = response.split('|');
              final device = NetworkDevice(
                name: parts[1],
                ip: datagram.address.address,
                port: int.parse(parts[2]),
              );
              if (!_discoveredDevices.any((d) => d.ip == device.ip)) {
                setState(() => _discoveredDevices.add(device));
              }
            }
          }
        }
      });

      await Future.delayed(const Duration(seconds: 10));
      socket.close();
    } catch (e) {
      _showError('Discovery failed: $e');
    } finally {
      setState(() => _isScanning = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WiFi Sharing'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: true,
                  label: Text('Send'),
                  icon: Icon(Icons.upload),
                ),
                ButtonSegment(
                  value: false,
                  label: Text('Receive'),
                  icon: Icon(Icons.download),
                ),
              ],
              selected: {_isSending},
              onSelectionChanged: (newSelection) {
                setState(() {
                  _isSending = newSelection.first;
                  _isDiscoverable = false;
                  _isScanning = false;
                  _discoveredDevices.clear();
                });
              },
            ),
            const SizedBox(height: 20),
            _isSending ? _buildSenderUI() : _buildReceiverUI(),
            const SizedBox(height: 20),
            Expanded(
              child: _isSending
                  ? _buildDeviceList()
                  : _buildReceiveStatus(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSenderUI() {
    return Column(
      children: [
        ElevatedButton(
          onPressed: _isScanning ? _stopScanning : _startScanning,
          child: Text(_isScanning ? 'Stop Scanning' : 'Start Device Scan'),
        ),
        const SizedBox(height: 10),
        Text(
          _isScanning
              ? 'Searching for receivers...'
              : 'Tap above to find receivers',
          style: TextStyle(color: Colors.grey[600]),
        ),
      ],
    );
  }

  Widget _buildReceiverUI() {
    return Column(
      children: [
        SwitchListTile(
          title: const Text('Make Discoverable'),
          value: _isDiscoverable,
          onChanged: _toggleDiscoverability,
        ),
        const SizedBox(height: 10),
        Text(
          _isDiscoverable
              ? 'Visible to other devices'
              : 'Not discoverable',
          style: TextStyle(color: Colors.grey[600]),
        ),
      ],
    );
  }

  Widget _buildDeviceList() {
    if (_discoveredDevices.isEmpty) {
      return const Center(child: Text('No devices found'));
    }

    return ListView.builder(
      itemCount: _discoveredDevices.length,
      itemBuilder: (context, index) {
        final device = _discoveredDevices[index];
        return ListTile(
          title: Text(device.name),
          subtitle: Text('${device.ip}:${device.port}'),
          trailing: IconButton(
            icon: const Icon(Icons.send),
            onPressed: () => _startFileTransfer(device),
          ),
        );
      },
    );
  }

  Widget _buildReceiveStatus() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.wifi, size: 50, color: Colors.blue),
        const SizedBox(height: 20),
        Text(
          _isDiscoverable
              ? 'Waiting for senders...'
              : 'Enable discoverability to receive',
          style: const TextStyle(fontSize: 18),
        ),
      ],
    );
  }

  void _startFileTransfer(NetworkDevice device) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send Files'),
        content: const Text('Select files to transfer'),
        actions: [
          TextButton(
            onPressed: () => _selectAndSendFiles(device),
            child: const Text('Choose Files'),
          ),
        ],
      ),
    );
  }

  Future<void> _selectAndSendFiles(NetworkDevice device) async {
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (result == null || result.files.isEmpty) return;

      for (final file in result.files) {
        if (file.path != null) {
          await _sendFile(device, file.path!);
        }
      }
    } catch (e) {
      _showError('File selection failed: $e');
    }
  }

  Future<void> _sendFile(NetworkDevice device, String filePath) async {
    final file = File(filePath);
    final fileName = file.path.split('/').last;
    final fileStream = file.openRead();
    final contentLength = await file.length();

    try {
      final client = HttpClient();
      final request = await client.postUrl(
        Uri.parse('http://${device.ip}:${device.port}/upload'),
      );
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
      request.headers.add('filename', fileName);
      request.contentLength = contentLength;

      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => TransferProgressDialog(
          fileName: fileName,
          fileSize: contentLength,
          stream: fileStream.cast<Uint8List>(), // Convert stream type
          onCancel: () => client.close(),
        ),
      );

      await request.addStream(fileStream);
      final response = await request.close();

      if (response.statusCode == HttpStatus.ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Successfully sent $fileName')),
        );
      } else {
        _showError('Failed to send $fileName');
      }
    } catch (e) {
      _showError('Transfer error: $e');
    }
  }

  void _stopScanning() {
    setState(() {
      _isScanning = false;
      _discoveredDevices.clear();
    });
  }

  Future<void> _stopServer() async {
    await _server?.close();
    _udpSocket?.close();
    setState(() {
      _isServing = false;
      _discoveredDevices.clear();
    });
  }
}

class NetworkDevice {
  final String name;
  final String ip;
  final int port;

  NetworkDevice({
    required this.name,
    required this.ip,
    required this.port,
  });

  factory NetworkDevice.fromJson(Map<String, dynamic> json) => NetworkDevice(
    name: json['name'],
    ip: json['ip'],
    port: json['port'],
  );
}

class TransferProgressDialog extends StatefulWidget {
  final String fileName;
  final int fileSize;
  final Stream<Uint8List> stream;
  final VoidCallback onCancel;

  const TransferProgressDialog({
    required this.fileName,
    required this.fileSize,
    required this.stream,
    required this.onCancel,
  });

  @override
  _TransferProgressDialogState createState() => _TransferProgressDialogState();
}

class _TransferProgressDialogState extends State<TransferProgressDialog> {
  int _bytesTransferred = 0;
  bool _isComplete = false;

  @override
  void initState() {
    super.initState();
    widget.stream.listen(
          (data) => setState(() => _bytesTransferred += data.length),
      onDone: () => setState(() => _isComplete = true),
      onError: (e) => Navigator.pop(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Sending ${widget.fileName}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            value: _bytesTransferred / widget.fileSize,
          ),
          const SizedBox(height: 10),
          Text('${(_bytesTransferred / 1024).toStringAsFixed(1)}KB / '
              '${(widget.fileSize / 1024).toStringAsFixed(1)}KB'),
        ],
      ),
      actions: [
        if (!_isComplete)
          TextButton(
            onPressed: () {
              widget.onCancel();
              Navigator.pop(context);
            },
            child: const Text('Cancel'),
          ),
        TextButton(
          onPressed: Navigator.of(context).pop,
          child: Text(_isComplete ? 'Close' : 'OK'),
        ),
      ],
    );
  }
}