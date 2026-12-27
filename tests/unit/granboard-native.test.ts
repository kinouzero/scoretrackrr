import { expect, test, vi } from 'vitest';
import { nativeConnector } from '#lib/application/granboard/native';
import { lightUuid, notifyUuid, serviceUuid } from '#lib/application/granboard/protocol';
import type { BoardReceiver } from '#lib/application/granboard/connection';

const client = vi.hoisted(() => ({
  initialize: vi.fn(),
  requestDevice: vi.fn(async () => ({ deviceId: 'board' })),
  connect: vi.fn<(id: string, lost: () => void) => void>(),
  disconnect: vi.fn(async () => {}),
  getServices: vi.fn(),
  startNotifications:
    vi.fn<(id: string, service: string, uuid: string, notify: (data: DataView) => void) => void>(),
  writeWithoutResponse: vi.fn(),
}));
vi.mock('@capacitor-community/bluetooth-le', () => ({ BleClient: client }));

function listener() {
  return { frame: vi.fn(), lost: vi.fn(), ready: vi.fn<BoardReceiver['ready']>() };
}

test('direct BLE forwards board events and LEDs, reconnects and ignores stale callbacks', async () => {
  vi.clearAllMocks();
  client.getServices.mockResolvedValue([
    {
      uuid: serviceUuid.toUpperCase(),
      characteristics: [
        { uuid: notifyUuid, properties: { notify: true } },
        { uuid: lightUuid, properties: { writeWithoutResponse: true } },
      ],
    },
  ]);
  const connect = nativeConnector();
  const first = new AbortController();
  const receiver = listener();
  await connect(first.signal, receiver);
  expect(client.requestDevice).toHaveBeenCalledWith({ services: [serviceUuid] });
  const notify = client.startNotifications.mock.calls[0]![3];
  const sample = new TextEncoder().encode('_BTN@_');
  notify(new DataView(sample.buffer, 1, 4));
  notify(new DataView(sample.buffer));
  expect(receiver.frame).toHaveBeenCalledExactlyOnceWith('BTN@');
  const write = receiver.ready.mock.calls[0]![0]!;
  const lights = new Uint8Array([0, 3, 5, 0]);
  await write(lights.subarray(1, 3));
  expect(client.writeWithoutResponse).toHaveBeenCalledWith(
    'board',
    serviceUuid,
    lightUuid,
    new DataView(lights.buffer, 1, 2),
  );
  const lost = client.connect.mock.calls[0]![1];
  lost();
  first.abort();
  expect(client.disconnect).toHaveBeenCalledWith('board');
  const second = new AbortController();
  await connect(second.signal, receiver);
  expect(client.requestDevice).toHaveBeenCalledTimes(1);
  expect(client.connect).toHaveBeenCalledTimes(2);
  lost();
  notify(new DataView(sample.buffer, 1, 4));
  expect(receiver.lost).toHaveBeenCalledTimes(1);
  expect(receiver.frame).toHaveBeenCalledTimes(1);
  await expect(write(lights)).rejects.toMatchObject({ name: 'AbortError' });
  second.abort();
});

test('direct BLE accepts a single fallback input without LED support but rejects ambiguous input', async () => {
  const receiver = listener();
  const connect = nativeConnector();
  const input = { uuid: 'other', properties: { notify: true } };
  client.getServices
    .mockResolvedValueOnce([{ uuid: serviceUuid, characteristics: [input] }])
    .mockResolvedValueOnce([
      { uuid: serviceUuid, characteristics: [input, { ...input, uuid: 'second' }] },
    ]);
  const first = new AbortController();
  await connect(first.signal, receiver);
  expect(receiver.ready).toHaveBeenCalledExactlyOnceWith();
  first.abort();
  const second = new AbortController();
  await expect(connect(second.signal, receiver)).rejects.toThrow('notification');
  expect(receiver.ready).toHaveBeenCalledTimes(1);
  second.abort();
});

test('canceling while the native chooser is open never connects a late selection', async () => {
  vi.clearAllMocks();
  const controller = new AbortController();
  client.requestDevice.mockImplementationOnce(async () => {
    controller.abort();
    return { deviceId: 'late' };
  });
  await expect(nativeConnector()(controller.signal, listener())).rejects.toMatchObject({
    name: 'AbortError',
  });
  expect(client.connect).not.toHaveBeenCalled();
});
