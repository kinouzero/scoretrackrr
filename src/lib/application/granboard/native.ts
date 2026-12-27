import type { BoardConnector } from './connection';
import { notifyUuid, serviceUuid, lightUuid } from './protocol';

// The session reuses this connector across retries and discards it at match end.
export function nativeConnector(): BoardConnector {
  let selected: string | undefined;
  return async (signal, receiver) => {
    signal.throwIfAborted();
    const { BleClient } = await import('@capacitor-community/bluetooth-le');
    signal.throwIfAborted();
    if (!selected) {
      await BleClient.initialize({ androidNeverForLocation: true });
      signal.throwIfAborted();
      selected = (await BleClient.requestDevice({ services: [serviceUuid] })).deviceId;
    }
    const id = selected;
    signal.throwIfAborted();
    const disconnect = () => {
      // The board may already be out of range when the session is canceled.
      void BleClient.disconnect(id).catch(() => {});
    };
    signal.addEventListener('abort', disconnect, { once: true });
    await BleClient.connect(id, () => {
      if (!signal.aborted) receiver.lost();
    });
    signal.throwIfAborted();
    const services = await BleClient.getServices(id);
    const characteristics =
      services.find((s) => s.uuid.toLowerCase() === serviceUuid)?.characteristics ?? [];
    const notifications = characteristics.filter((c) => c.properties.notify);
    const input =
      notifications.find((c) => c.uuid.toLowerCase() === notifyUuid) ??
      (notifications.length === 1 ? notifications[0] : undefined);
    if (!input) throw new Error('No GranBoard notification characteristic');
    signal.throwIfAborted();
    await BleClient.startNotifications(id, serviceUuid, input.uuid, (value) => {
      if (signal.aborted || value.byteLength > 5) return;
      receiver.frame(
        String.fromCharCode(...new Uint8Array(value.buffer, value.byteOffset, value.byteLength)),
      );
    });
    signal.throwIfAborted();
    const output = characteristics.find((c) => c.uuid.toLowerCase() === lightUuid);
    if (!output || !(output.properties.writeWithoutResponse || output.properties.write)) {
      receiver.ready();
      return;
    }
    receiver.ready(async (frame) => {
      signal.throwIfAborted();
      const bytes = new DataView(frame.buffer, frame.byteOffset, frame.byteLength);
      if (output.properties.writeWithoutResponse)
        await BleClient.writeWithoutResponse(id, serviceUuid, output.uuid, bytes);
      else await BleClient.write(id, serviceUuid, output.uuid, bytes);
    });
  };
}
