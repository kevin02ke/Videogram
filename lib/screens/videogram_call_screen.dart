import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/messaging_service.dart';

/// One-to-one WebRTC call surface. Signaling is carried by the existing
/// Supabase calls/call_signals tables; media itself is peer-to-peer.
class VideogramCallScreen extends StatefulWidget {
  const VideogramCallScreen({super.key, required this.callId, required this.isCaller,
    required this.video, required this.peerName});
  final String callId;
  final bool isCaller;
  final bool video;
  final String peerName;
  @override
  State<VideogramCallScreen> createState() => _VideogramCallScreenState();
}

class _VideogramCallScreenState extends State<VideogramCallScreen> {
  final _local = RTCVideoRenderer();
  final _remote = RTCVideoRenderer();
  RTCPeerConnection? _pc;
  MediaStream? _stream;
  RealtimeChannel? _signals;
  bool _muted = false, _cameraOff = false, _connected = false, _starting = true, _hasRemoteDescription = false;
  String _status = 'Preparing call…';
  final List<RTCIceCandidate> _pendingIce = [];

  Map<String, dynamic> get _config => {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
    'sdpSemantics': 'unified-plan',
  };

  @override
  void initState() { super.initState(); _initialize(); }

  Future<void> _initialize() async {
    try {
      await _local.initialize(); await _remote.initialize();
      _stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': widget.video ? {'facingMode': 'user', 'width': 640, 'height': 480} : false,
      });
      _local.srcObject = _stream;
      _pc = await createPeerConnection(_config);
      for (final track in _stream!.getTracks()) {
        await _pc!.addTrack(track, _stream!);
      }
      _pc!.onTrack = (event) {
        if (event.streams.isNotEmpty && mounted) setState(() { _remote.srcObject = event.streams.first; });
      };
      _pc!.onIceCandidate = (candidate) {
        if (candidate.candidate != null) {
          _send('ice', {'candidate': candidate.candidate, 'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex});
        }
      };
      _pc!.onConnectionState = (state) {
        if (!mounted) return;
        setState(() {
          _connected = state == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
          _status = _connected ? 'Connected' : state.toString().split('.').last;
        });
      };
      _signals = Supabase.instance.client.channel('videogram-call-signals-${widget.callId}')
        .onPostgresChanges(event: PostgresChangeEvent.insert, schema: 'public',
          table: 'call_signals',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'call_id', value: widget.callId),
          callback: (payload) { _handleSignal(Map<String, dynamic>.from(payload.newRecord)); })
        .subscribe();
      if (widget.isCaller) await _makeOffer();
      if (mounted) setState(() { _starting = false; _status = widget.isCaller ? 'Calling…' : 'Incoming call'; });
    } catch (e) {
      if (mounted) setState(() { _starting = false; _status = 'Call setup failed: $e'; });
    }
  }

  Future<void> _send(String type, Map<String, dynamic> payload) async {
    try { await MessagingService.instance.sendCallSignal(widget.callId, type, payload); }
    catch (e) { if (mounted) setState(() => _status = 'Signaling error: $e'); }
  }

  Future<void> _makeOffer() async {
    final offer = await _pc!.createOffer();
    await _pc!.setLocalDescription(offer);
    await _send('offer', {'sdp': offer.sdp, 'type': offer.type});
  }

  Future<void> _handleSignal(Map<String, dynamic> row) async {
    if (row['sender_id'] == Supabase.instance.client.auth.currentUser?.id) return;
    final raw = row['payload'];
    Map<String, dynamic> data;
    try { data = raw is String ? Map<String, dynamic>.from(jsonDecode(raw)) : Map<String, dynamic>.from(raw as Map); }
    catch (_) { return; }
    final pc = _pc; if (pc == null) return;
    try {
      switch (row['type']) {
        case 'offer':
          await pc.setRemoteDescription(RTCSessionDescription(data['sdp'], data['type']));
          _hasRemoteDescription = true;
          final answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          await _send('answer', {'sdp': answer.sdp, 'type': answer.type});
          for (final ice in _pendingIce) { await pc.addCandidate(ice); }
          _pendingIce.clear();
          await Supabase.instance.client.from('calls').update({'status': 'accepted'}).eq('id', widget.callId);
          if (mounted) setState(() => _status = 'Connecting…');
          break;
        case 'answer':
          await pc.setRemoteDescription(RTCSessionDescription(data['sdp'], data['type']));
          _hasRemoteDescription = true;
          for (final ice in _pendingIce) { await pc.addCandidate(ice); }
          _pendingIce.clear();
          break;
        case 'ice':
          final candidate = RTCIceCandidate(data['candidate'], data['sdpMid'], data['sdpMLineIndex']);
          if (!_hasRemoteDescription) { _pendingIce.add(candidate); }
          else { await pc.addCandidate(candidate); }
          break;
        case 'hangup':
        case 'reject':
          if (mounted) Navigator.of(context).pop();
          break;
      }
    } catch (e) { if (mounted) setState(() => _status = 'Call negotiation error: $e'); }
  }

  Future<void> _toggleMute() async {
    final tracks = _stream?.getAudioTracks() ?? [];
    for (final t in tracks) { t.enabled = _muted; }
    if (mounted) setState(() => _muted = !_muted);
  }
  Future<void> _toggleCamera() async {
    final tracks = _stream?.getVideoTracks() ?? [];
    for (final t in tracks) { t.enabled = _cameraOff; }
    if (mounted) setState(() => _cameraOff = !_cameraOff);
  }

  Future<void> _end({bool reject = false}) async {
    try {
      await _send(reject ? 'reject' : 'hangup', {});
      await Supabase.instance.client.from('calls').update({'status': reject ? 'rejected' : 'ended',
        'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', widget.callId);
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    final channel = _signals;
    if (channel != null) Supabase.instance.client.removeChannel(channel);
    _stream?.getTracks().forEach((track) => track.stop());
    _pc?.close(); _local.srcObject = null; _remote.srcObject = null;
    _local.dispose(); _remote.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF090B10),
    body: SafeArea(child: Stack(children: [
      if (widget.video && _remote.srcObject != null)
        Positioned.fill(child: RTCVideoView(_remote, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))
      else Positioned.fill(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(radius: 54, child: Text(widget.peerName.isEmpty ? 'V' : widget.peerName[0].toUpperCase(),
          style: const TextStyle(fontSize: 38))),
        const SizedBox(height: 18), Text(widget.peerName, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10), Text(_status, style: const TextStyle(color: Colors.white70)),
      ]))),
      if (widget.video && _local.srcObject != null)
        Positioned(right: 18, top: 18, width: 112, height: 158,
          child: ClipRRect(borderRadius: BorderRadius.circular(14), child: RTCVideoView(_local,
            mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))),
      if (_starting) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator()),
      Positioned(left: 0, right: 0, bottom: 28, child: Column(children: [
        Text(_status, style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 20),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _control(_muted ? Icons.mic_off : Icons.mic, _toggleMute, _muted),
          if (widget.video) const SizedBox(width: 18),
          if (widget.video) _control(_cameraOff ? Icons.videocam_off : Icons.videocam, _toggleCamera, _cameraOff),
          const SizedBox(width: 18),
          _control(Icons.call_end, () => _end(), true, red: true),
        ]),
      ])),
    ])),
  );

  Widget _control(IconData icon, VoidCallback action, bool selected, {bool red = false}) =>
    CircleAvatar(radius: 29, backgroundColor: red ? Colors.red : (selected ? Colors.white24 : Colors.white12),
      child: IconButton(onPressed: action, icon: Icon(icon, color: Colors.white)));
}
