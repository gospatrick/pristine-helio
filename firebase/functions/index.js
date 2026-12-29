const crypto = require('crypto');
const admin = require('firebase-admin');
const { onRequest } = require('firebase-functions/v2/https');

admin.initializeApp();
const db = admin.database();

const USERNAME_RE = /^[a-z0-9_]{3,24}$/;
const DEVICE_ID_RE = /^[A-Z0-9_-]{4,32}$/;

function sha256Hex(value) {
  return crypto.createHash('sha256').update(String(value), 'utf8').digest('hex');
}

function timingSafeEqualHex(a, b) {
  const bufA = Buffer.from(String(a), 'hex');
  const bufB = Buffer.from(String(b), 'hex');
  if (bufA.length === 0 || bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

async function verifyBearerToken(req) {
  const authHeader = req.get('Authorization') || '';
  const match = /^Bearer\s+(.+)$/i.exec(authHeader);
  if (!match) {
    const err = new Error('Missing Authorization Bearer token.');
    err.status = 401;
    err.code = 'UNAUTHENTICATED';
    throw err;
  }
  try {
    return await admin.auth().verifyIdToken(match[1], true);
  } catch (_) {
    const err = new Error('Invalid or expired authentication token.');
    err.status = 401;
    err.code = 'UNAUTHENTICATED';
    throw err;
  }
}

function sendError(res, err) {
  const status = err.status || 400;
  res.status(status).json({
    error: {
      code: err.code || 'BAD_REQUEST',
      message: err.message || 'Request failed.',
    },
  });
}

function applyCors(req, res) {
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Headers', 'Content-Type, Authorization');
  res.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
  if (req.method === 'OPTIONS') {
    res.status(204).send('');
    return true;
  }
  if (req.method !== 'POST') {
    res.status(405).json({ error: { code: 'METHOD_NOT_ALLOWED', message: 'POST required.' } });
    return true;
  }
  return false;
}

/**
 * 1. reserveUsernameAndCreateProfile
 * Transactionally reserves /usernames/{usernameLower} and writes /users/{uid}.
 * Never stores plaintext passwords or password hashes.
 */
exports.reserveUsernameAndCreateProfile = onRequest(async (req, res) => {
  if (applyCors(req, res)) return;
  try {
    const decoded = await verifyBearerToken(req);
    if (decoded.is_device === true) {
      return res.status(403).json({
        error: { code: 'FORBIDDEN', message: 'Device credentials cannot create customer profiles.' },
      });
    }

    const fullName = String(req.body?.fullName || '').trim();
    const rawUsername = String(req.body?.username || '').trim().toLowerCase();

    if (fullName.length < 2 || fullName.length > 80) {
      return res.status(400).json({
        error: { code: 'INVALID_FULL_NAME', message: 'Full name must be between 2 and 80 characters.' },
      });
    }
    if (!USERNAME_RE.test(rawUsername)) {
      return res.status(400).json({
        error: {
          code: 'INVALID_USERNAME',
          message: 'Username must be 3–24 lowercase letters, digits, or underscores.',
        },
      });
    }

    const uid = decoded.uid;
    const email = String(decoded.email || '').trim();
    const nowIso = new Date().toISOString();

    const usernameRef = db.ref(`usernames/${rawUsername}`);
    const txResult = await usernameRef.transaction((current) => {
      if (current === null) {
        return { uid, reservedAt: nowIso };
      }
      if (current && current.uid === uid) {
        return current;
      }
      return; // Abort transaction: username already taken
    });

    if (!txResult.committed) {
      return res.status(409).json({
        error: { code: 'USERNAME_TAKEN', message: 'That username is already taken.' },
      });
    }

    await db.ref(`users/${uid}`).set({
      uid,
      fullName,
      username: rawUsername,
      email,
      createdAt: nowIso,
    });

    await admin.auth().updateUser(uid, { displayName: fullName });

    res.status(200).json({
      uid,
      fullName,
      username: rawUsername,
      email,
      createdAt: nowIso,
    });
  } catch (err) {
    sendError(res, err);
  }
});

/**
 * 2. claimDeviceWithPairingCode
 * Validates a short-lived, single-use pairing code hash via RTDB transaction,
 * verifies the device is unowned, and atomically assigns ownerUid.
 */
exports.claimDeviceWithPairingCode = onRequest(async (req, res) => {
  if (applyCors(req, res)) return;
  try {
    const decoded = await verifyBearerToken(req);
    if (decoded.is_device === true) {
      return res.status(403).json({
        error: { code: 'FORBIDDEN', message: 'Devices cannot claim devices.' },
      });
    }
    if (decoded.email_verified !== true) {
      return res.status(403).json({
        error: {
          code: 'EMAIL_NOT_VERIFIED',
          message: 'Verify your email address before pairing an ESP32 device.',
        },
      });
    }

    const rawCode = String(req.body?.pairingCode || '').trim();
    const customName = String(req.body?.displayName || '').trim();
    const arrayZone = String(req.body?.arrayZone || 'Primary Solar Array').trim();
    if (rawCode.length < 8) {
      return res.status(400).json({
        error: { code: 'INVALID_PAIRING_CODE', message: 'Invalid pairing code.' },
      });
    }

    const codeHash = sha256Hex(rawCode);
    const codeRef = db.ref(`pairing_codes/${codeHash}`);
    let failureCode = null;
    let claimedRecord = null;
    const nowMs = Date.now();
    const nowIso = new Date(nowMs).toISOString();

    const codeTx = await codeRef.transaction((current) => {
      if (current === null) {
        failureCode = 'INVALID_PAIRING_CODE';
        return;
      }
      if (current.used === true) {
        failureCode = 'PAIRING_CODE_USED';
        return;
      }
      if (typeof current.expiresAtMs !== 'number' || current.expiresAtMs <= nowMs) {
        failureCode = 'EXPIRED_PAIRING_CODE';
        return;
      }
      claimedRecord = current;
      return {
        ...current,
        used: true,
        claimedByUid: decoded.uid,
        claimedAt: nowIso,
      };
    });

    if (!codeTx.committed || !claimedRecord) {
      const code = failureCode || 'INVALID_PAIRING_CODE';
      const status = code === 'EXPIRED_PAIRING_CODE' ? 410 : 409;
      return res.status(status).json({
        error: { code, message: `Pairing failed (${code}).` },
      });
    }

    const deviceId = String(claimedRecord.deviceId || '').trim();
    if (!DEVICE_ID_RE.test(deviceId)) {
      return res.status(400).json({
        error: { code: 'INVALID_DEVICE_ID', message: 'Provisioned device ID is invalid.' },
      });
    }

    const deviceRef = db.ref(`devices/${deviceId}`);
    const deviceTx = await deviceRef.transaction((currentDevice) => {
      const dev = currentDevice || {};
      if (dev.ownerUid && dev.ownerUid !== decoded.uid) {
        return; // Already owned by another customer
      }
      return {
        ...dev,
        ownerUid: decoded.uid,
        deviceModel: dev.deviceModel || claimedRecord.deviceModel || 'ESP32-S3',
        registeredAt: dev.registeredAt || nowIso,
        metadata: {
          ...(dev.metadata || {}),
          device_id: deviceId,
          name: customName || dev.metadata?.name || `Solar Unit (${deviceId})`,
          array_zone: arrayZone || dev.metadata?.array_zone || 'Primary Solar Array',
          updated_at: nowIso,
        },
      };
    });

    if (!deviceTx.committed) {
      return res.status(409).json({
        error: {
          code: 'DEVICE_ALREADY_OWNED',
          message: 'This ESP32 device is already owned by another customer.',
        },
      });
    }

    await db.ref(`user_devices/${decoded.uid}/${deviceId}`).set(true);
    const updatedDevice = deviceTx.snapshot.val();

    res.status(200).json({
      device: {
        id: deviceId,
        name: updatedDevice.metadata?.name || deviceId,
        device_model: updatedDevice.deviceModel || 'ESP32-S3',
        array_zone: updatedDevice.metadata?.array_zone || 'Primary Solar Array',
        ownerUid: decoded.uid,
        registeredAt: updatedDevice.registeredAt,
      },
    });
  } catch (err) {
    sendError(res, err);
  }
});

/**
 * 3. transferDeviceOwnership
 * Administrative operation only (requires custom claim role === 'admin').
 * Moves device ownership from existing ownerUid to newOwnerUid and logs audit trail.
 */
exports.transferDeviceOwnership = onRequest(async (req, res) => {
  if (applyCors(req, res)) return;
  try {
    const decoded = await verifyBearerToken(req);
    if (decoded.role !== 'admin') {
      return res.status(403).json({
        error: {
          code: 'FORBIDDEN',
          message: 'Only administrators may transfer ESP32 device ownership.',
        },
      });
    }

    const deviceId = String(req.body?.deviceId || '').trim();
    const newOwnerUid = String(req.body?.newOwnerUid || '').trim();
    if (!DEVICE_ID_RE.test(deviceId) || !newOwnerUid) {
      return res.status(400).json({
        error: { code: 'INVALID_ARGUMENT', message: 'Valid deviceId and newOwnerUid are required.' },
      });
    }

    await admin.auth().getUser(newOwnerUid); // Throws if target user does not exist
    const devRef = db.ref(`devices/${deviceId}`);
    const snap = await devRef.get();
    if (!snap.exists()) {
      return res.status(404).json({
        error: { code: 'DEVICE_NOT_FOUND', message: 'Device not registered.' },
      });
    }

    const dev = snap.val();
    const oldOwnerUid = dev.ownerUid || null;
    const nowIso = new Date().toISOString();

    const updates = {};
    updates[`devices/${deviceId}/ownerUid`] = newOwnerUid;
    if (oldOwnerUid && oldOwnerUid !== newOwnerUid) {
      updates[`user_devices/${oldOwnerUid}/${deviceId}`] = null;
    }
    updates[`user_devices/${newOwnerUid}/${deviceId}`] = true;

    await db.ref().update(updates);
    await db.ref('ownership_audit').push({
      deviceId,
      fromUid: oldOwnerUid,
      toUid: newOwnerUid,
      transferredBy: decoded.uid,
      transferredAt: nowIso,
    });

    res.status(200).json({ deviceId, fromUid: oldOwnerUid, toUid: newOwnerUid, transferredAt: nowIso });
  } catch (err) {
    sendError(res, err);
  }
});

/**
 * 4. provisionEsp32Device
 * Admin-only factory provisioning: registers unique deviceId, stores SHA-256 hash
 * of individual device secret in /device_acl/{deviceId}, and issues a 15-minute
 * one-time pairing code stored only as SHA-256 hash.
 */
exports.provisionEsp32Device = onRequest(async (req, res) => {
  if (applyCors(req, res)) return;
  try {
    const decoded = await verifyBearerToken(req);
    if (decoded.role !== 'admin') {
      return res.status(403).json({
        error: { code: 'FORBIDDEN', message: 'Admin privileges required.' },
      });
    }

    const deviceId = String(req.body?.deviceId || '').trim();
    const deviceModel = String(req.body?.deviceModel || 'ESP32-S3').trim();
    if (!DEVICE_ID_RE.test(deviceId)) {
      return res.status(400).json({
        error: { code: 'INVALID_DEVICE_ID', message: 'Device ID must match ^[A-Z0-9_-]{4,32}$.' },
      });
    }

    const pairingCode = crypto.randomBytes(6).toString('hex').toUpperCase();
    const deviceSecret = crypto.randomBytes(24).toString('hex');
    const nowMs = Date.now();
    const expiresAtMs = nowMs + 15 * 60 * 1000;

    await db.ref(`device_acl/${deviceId}`).set({
      deviceId,
      secretHash: sha256Hex(deviceSecret),
      provisionedAt: new Date(nowMs).toISOString(),
    });

    await db.ref(`devices/${deviceId}`).update({
      deviceModel,
      metadata: {
        device_id: deviceId,
        name: `Solar Unit (${deviceId})`,
        array_zone: 'Primary Solar Array',
      },
    });

    await db.ref(`pairing_codes/${sha256Hex(pairingCode)}`).set({
      deviceId,
      deviceModel,
      used: false,
      createdAt: new Date(nowMs).toISOString(),
      expiresAtMs,
    });

    // Return plaintext pairingCode & deviceSecret ONCE during secure factory provisioning
    res.status(200).json({
      deviceId,
      deviceModel,
      pairingCode,
      deviceSecret,
      expiresAt: new Date(expiresAtMs).toISOString(),
    });
  } catch (err) {
    sendError(res, err);
  }
});

/**
 * 5. authenticateEsp32Device
 * Verifies individual ESP32 credentials and issues a short-lived custom token
 * with { device_id, is_device: true } claims (no customer credentials on ESP32).
 */
exports.authenticateEsp32Device = onRequest(async (req, res) => {
  if (applyCors(req, res)) return;
  try {
    const deviceId = String(req.body?.deviceId || '').trim();
    const deviceSecret = String(req.body?.deviceSecret || '').trim();
    if (!DEVICE_ID_RE.test(deviceId) || !deviceSecret) {
      return res.status(400).json({
        error: { code: 'INVALID_CREDENTIALS', message: 'Missing device credentials.' },
      });
    }

    const aclSnap = await db.ref(`device_acl/${deviceId}`).get();
    if (!aclSnap.exists()) {
      return res.status(403).json({
        error: { code: 'UNAUTHORIZED_DEVICE', message: 'Device not provisioned.' },
      });
    }

    const acl = aclSnap.val();
    const submittedHash = sha256Hex(deviceSecret);
    if (!timingSafeEqualHex(acl.secretHash, submittedHash)) {
      return res.status(403).json({
        error: { code: 'UNAUTHORIZED_DEVICE', message: 'Invalid device credential.' },
      });
    }

    const customToken = await admin.auth().createCustomToken(`device:${deviceId}`, {
      device_id: deviceId,
      is_device: true,
    });

    res.status(200).json({ deviceId, customToken });
  } catch (err) {
    sendError(res, err);
  }
});
