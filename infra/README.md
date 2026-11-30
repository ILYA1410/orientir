# Orientir internet relay

Phone → HTTPS relay → workstation agent → local Orientir. A workstation only makes outbound connections. The relay stores media in memory while handling a request and discards it afterwards.

The VPS release endpoint is `https://95.182.121.37:8447`. The public certificate in this directory is embedded in Android for this endpoint. Keep the TLS private key, phone access key and workstation credentials outside Git. A different HTTPS hostname uses standard platform trust.

## Add a workstation

1. Copy the application source, install its backend dependencies and models, and load a vision model in LM Studio.
2. Obtain that workstation's individual enrollment configuration from the relay operator. Format:

   ```json
   {
     "relay": "https://95.182.121.37:8447",
     "name": "backup",
     "token": "<workstation token>",
     "local": "http://127.0.0.1:18765",
     "local_code": "<local backend code>"
   }
   ```

3. Start the local backend on loopback and set `ORIENTIR_LOCAL_CODE` to the matching `local_code` before launch.

   ```powershell
   python server.py --host 127.0.0.1 --port 18765 --vlm auto
   python infra/worker.py --config worker-config.json --cert infra/relay-cert.pem
   ```

Keep the configuration in a private location and use its path for `--config`. Each workstation uses a distinct `name` and token. The relay checks the backend every two seconds via the agent, prefers a loaded vision model, and considers a station unavailable after eight seconds without a heartbeat. A failed image or voice request can retry on the next healthy station. If no station is available the app can still detect the wake phrase.

## Relay process

Run `relay.py --config config.json --cert tls.pem --key tls.key --port 8447` on Python 3.10 or later. The configuration is a JSON object with `phone_token` and a `stations` object mapping workstation names to tokens. Use random tokens and keep the configuration readable only by the service account.

For a quick check from Windows, use `curl.exe --cacert infra/relay-cert.pem https://95.182.121.37:8447/health`. A 401 confirms HTTPS and that application authorization is enforced. With the phone key in the `X-Orientir-Code` request header, a healthy workstation returns 200. HTTP without TLS is unsupported.
