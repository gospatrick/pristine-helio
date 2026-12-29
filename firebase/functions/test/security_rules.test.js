const fs = require('fs');
const path = require('path');
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require('@firebase/rules-unit-testing');

describe('Pristine Helio Realtime Database Security Rules', function () {
  this.timeout(10000);
  let testEnv;

  before(async () => {
    const rules = fs.readFileSync(
      path.join(__dirname, '..', '..', 'database.rules.json'),
      'utf8'
    );
    testEnv = await initializeTestEnvironment({
      projectId: 'pristine-helio-rules-test',
      database: { rules },
    });
  });

  beforeEach(async () => {
    await testEnv.clearDatabase();
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.database();
      await db.ref('users/custA').set({
        uid: 'custA',
        fullName: 'Customer A',
        username: 'customera',
        email: 'a@example.com',
      });
      await db.ref('usernames/customera').set({ uid: 'custA' });
      await db.ref('devices/SOLAR_001').set({
        ownerUid: 'custA',
        deviceModel: 'ESP32-S3',
        registeredAt: '2026-12-01T00:00:00Z',
        metadata: { device_id: 'SOLAR_001', name: 'Solar Unit 01' },
      });
      await db.ref('devices/SOLAR_002').set({
        ownerUid: 'custB',
        deviceModel: 'ESP32-S3',
        registeredAt: '2026-12-01T00:00:00Z',
        metadata: { device_id: 'SOLAR_002', name: 'Solar Unit 02' },
      });
      await db.ref('pairing_codes/secret_hash').set({
        deviceId: 'SOLAR_003',
        used: false,
        expiresAtMs: Date.now() + 60000,
      });
    });
  });

  after(async () => {
    await testEnv.cleanup();
  });

  it('denies unauthenticated reads and writes by default', async () => {
    const unauth = testEnv.unauthenticatedContext().database();
    await assertFails(unauth.ref('devices/SOLAR_001').get());
    await assertFails(unauth.ref('users/custA').get());
    await assertFails(unauth.ref('solar_system/live_data').get());
    await assertFails(unauth.ref('pairing_codes/secret_hash').get());
  });

  it('allows Customer A to read only owned devices and blocks Customer B devices', async () => {
    const custA = testEnv
      .authenticatedContext('custA', { email_verified: true })
      .database();
    await assertSucceeds(custA.ref('devices/SOLAR_001').get());
    await assertFails(custA.ref('devices/SOLAR_002').get());
  });

  it('prevents Customer A from modifying device ownerUid or creating arbitrary devices', async () => {
    const custA = testEnv
      .authenticatedContext('custA', { email_verified: true })
      .database();
    await assertFails(custA.ref('devices/SOLAR_001/ownerUid').set('custB'));
    await assertFails(custA.ref('devices/SOLAR_002/ownerUid').set('custA'));
    await assertFails(
      custA.ref('devices/SOLAR_999').set({ ownerUid: 'custA' })
    );
  });

  it('prevents customers and devices from reading pairing_codes or usernames', async () => {
    const custA = testEnv
      .authenticatedContext('custA', { email_verified: true })
      .database();
    await assertFails(custA.ref('pairing_codes/secret_hash').get());
    await assertFails(custA.ref('usernames/customera').get());
  });

  it('allows authorized ESP32-S3 telemetry writes for its own device_id only and denies customer profile reads', async () => {
    const esp001 = testEnv
      .authenticatedContext('device:SOLAR_001', {
        is_device: true,
        device_id: 'SOLAR_001',
      })
      .database();
    await assertSucceeds(
      esp001.ref('devices/SOLAR_001/telemetry').set({
        temperature: 28.4,
        humidity: 60.1,
        voltage_v: 24.5,
        current_a: 4.2,
        power_w: 102.9,
        timestamp: '2026-12-01T10:00:00Z',
      })
    );
    await assertFails(
      esp001.ref('devices/SOLAR_002/telemetry').set({
        temperature: 28.4,
        timestamp: '2026-12-01T10:00:00Z',
      })
    );
    await assertFails(esp001.ref('users/custA').get());
  });
});
