// Host-owned `ClientWebSocket` transport for `/x/clickpm.odin/stream` (Protocol v1).
// Never sends a foreign `Origin` header (which Chord rejects with 403), marshals all receive/state
// callbacks to the UI `DispatcherQueue`, and requests fresh single-use tickets with exponential
// backoff (`1s .. 30s`) on transient disconnects.
using System.Diagnostics;
using System.Net.WebSockets;
using System.Threading.Channels;
using Microsoft.UI.Dispatching;

namespace Pi;

sealed class OdinTransport : IDisposable
{
	const int MaxFrameBytes = 1024 * 1024;
	const int CloseNormal = 1000;
	const int CloseUnauthorized = 4401;
	const int CloseForbidden = 4403;

	readonly DispatcherQueue dispatcher;
	readonly Action onOpen;
	readonly Action<byte[], bool> onReceive;
	readonly Action<int> onClosed;
	readonly Action requestFreshTicket;

	CancellationTokenSource? sessionCts;
	Channel<(byte[] Data, bool IsText)>? sendChannel;
	int reconnectAttempt;
	bool disposed;

	public OdinTransport(
		DispatcherQueue dispatcher,
		Action onOpen,
		Action<byte[], bool> onReceive,
		Action<int> onClosed,
		Action requestFreshTicket)
	{
		this.dispatcher = dispatcher;
		this.onOpen = onOpen;
		this.onReceive = onReceive;
		this.onClosed = onClosed;
		this.requestFreshTicket = requestFreshTicket;
	}

	public void Connect(Uri wsUri)
	{
		if (disposed) return;
		Disconnect(intentional: true);

		var cts = new CancellationTokenSource();
		var channel = Channel.CreateBounded<(byte[], bool)>(new BoundedChannelOptions(256)
		{
			SingleReader = true,
			FullMode = BoundedChannelFullMode.Wait,
		});
		sessionCts = cts;
		sendChannel = channel;

		_ = Task.Run(() => RunSessionAsync(wsUri, channel, cts.Token));
	}

	public void Send(byte[] payload, bool isText)
	{
		if (disposed || sendChannel is null) return;
		sendChannel.Writer.TryWrite((payload, isText));
	}

	public void Disconnect(bool intentional = true)
	{
		if (intentional) reconnectAttempt = 0;
		var cts = Interlocked.Exchange(ref sessionCts, null);
		var ch = Interlocked.Exchange(ref sendChannel, null);
		ch?.Writer.TryComplete();
		if (cts is not null)
		{
			try { cts.Cancel(); } catch { }
			cts.Dispose();
		}
	}

	public void Dispose()
	{
		if (disposed) return;
		disposed = true;
		Disconnect(intentional: true);
	}

	async Task RunSessionAsync(Uri wsUri, Channel<(byte[] Data, bool IsText)> outbound, CancellationToken ct)
	{
		using var socket = new ClientWebSocket();
		socket.Options.KeepAliveInterval = TimeSpan.FromSeconds(15);
		// Deliberately do NOT add an `Origin` header — Chord rejects foreign Origin headers with 403.

		int closeCode = 1006;
		bool opened = false;
		try
		{
			await socket.ConnectAsync(wsUri, ct).ConfigureAwait(false);
			opened = true;
			reconnectAttempt = 0;
			dispatcher.TryEnqueue(() =>
			{
				if (!disposed && !ct.IsCancellationRequested) onOpen();
			});

			using var sendCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
			var sendTask = PumpOutboundAsync(socket, outbound.Reader, sendCts.Token);
			closeCode = await PumpInboundAsync(socket, ct).ConfigureAwait(false);
			sendCts.Cancel();
			try { await sendTask.ConfigureAwait(false); } catch { }
		}
		catch (OperationCanceledException)
		{
			closeCode = CloseNormal;
		}
		catch (Exception ex)
		{
			Trace.WriteLine($"[pi_odin:transport] WebSocket error: {ex.Message}");
			closeCode = 1006;
		}
		finally
		{
			if (socket.State == WebSocketState.Open)
			{
				try
				{
					await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "closing", CancellationToken.None)
						.ConfigureAwait(false);
				}
				catch { }
			}
		}

		if (disposed || ct.IsCancellationRequested) return;

		int reportedCode = closeCode;
		dispatcher.TryEnqueue(() =>
		{
			if (disposed) return;
			if (opened || reportedCode != CloseNormal) onClosed(reportedCode);
		});

		if (reportedCode is CloseUnauthorized or CloseForbidden)
			return;

		int delaySec = Math.Min(30, 1 << Math.Min(reconnectAttempt, 5));
		reconnectAttempt++;
		try
		{
			await Task.Delay(TimeSpan.FromSeconds(delaySec), ct).ConfigureAwait(false);
		}
		catch (OperationCanceledException)
		{
			return;
		}

		dispatcher.TryEnqueue(() =>
		{
			if (!disposed && !ct.IsCancellationRequested) requestFreshTicket();
		});
	}

	static async Task PumpOutboundAsync(
		ClientWebSocket socket,
		ChannelReader<(byte[] Data, bool IsText)> reader,
		CancellationToken ct)
	{
		await foreach (var (data, isText) in reader.ReadAllAsync(ct).ConfigureAwait(false))
		{
			if (socket.State != WebSocketState.Open) break;
			var type = isText ? WebSocketMessageType.Text : WebSocketMessageType.Binary;
			await socket.SendAsync(data.AsMemory(), type, endOfMessage: true, ct).ConfigureAwait(false);
		}
	}

	async Task<int> PumpInboundAsync(ClientWebSocket socket, CancellationToken ct)
	{
		byte[] chunk = new byte[16 * 1024];
		using var frameBuffer = new MemoryStream(16 * 1024);

		while (!ct.IsCancellationRequested && socket.State == WebSocketState.Open)
		{
			frameBuffer.SetLength(0);
			WebSocketMessageType messageType;
			while (true)
			{
				var res = await socket.ReceiveAsync(chunk.AsMemory(), ct).ConfigureAwait(false);
				if (res.MessageType == WebSocketMessageType.Close)
					return (int)(socket.CloseStatus ?? WebSocketCloseStatus.NormalClosure);

				messageType = res.MessageType;
				if (frameBuffer.Length + res.Count > MaxFrameBytes)
					return (int)WebSocketCloseStatus.MessageTooBig;

				if (res.Count > 0) frameBuffer.Write(chunk, 0, res.Count);
				if (res.EndOfMessage) break;
			}

			byte[] payload = frameBuffer.ToArray();
			bool isText = messageType == WebSocketMessageType.Text;
			dispatcher.TryEnqueue(() =>
			{
				if (!disposed && !ct.IsCancellationRequested) onReceive(payload, isText);
			});
		}
		return (int)(socket.CloseStatus ?? WebSocketCloseStatus.EndpointUnavailable);
	}
}
