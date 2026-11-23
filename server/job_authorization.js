// Google verifies the signature, issuer, expiration and audience. The email check
// restricts execution to the service account configured for this scheduler.
export function jobAuthorization({ audience, serviceAccountEmail, verifyIdToken }) {
  return async (req, res, next) => {
    if (!audience || !serviceAccountEmail || !serviceAccountEmail.endsWith('.gserviceaccount.com')) {
      return res.status(503).json({ ok: false, error: 'job_auth_not_configured' });
    }
    const token = /^Bearer (\S+)$/i.exec(String(req.headers.authorization || ''))?.[1];
    if (!token) return res.status(401).json({ ok: false, error: 'unauthorized' });
    let claims;
    try {
      const ticket = await verifyIdToken({ idToken: token, audience });
      claims = ticket.getPayload();
    } catch (_) {
      return res.status(401).json({ ok: false, error: 'invalid_job_token' });
    }
    if (claims?.email !== serviceAccountEmail || claims.email_verified !== true) {
      return res.status(403).json({ ok: false, error: 'forbidden' });
    }
    return next();
  };
}
