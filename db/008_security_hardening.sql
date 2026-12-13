-- HushKey Vault - Security Hardening: Shares
-- Part 8: Remove public read/update access to shares table.
-- Anonymous access now goes through token-gated RPCs only.
--
-- IMPORTANT: Run this BEFORE deploying the frontend that calls these RPCs.
-- Run the whole file in one go in the Supabase SQL editor.

BEGIN;

-- ============================================================================
-- DROP DANGEROUS POLICIES
-- ============================================================================

-- Allowed anyone with the anon key to read every share row
-- (encrypted_data, password_hash, tokens, recipient emails).
DROP POLICY IF EXISTS "Allow public read access to shares" ON shares;

-- Allowed anyone to revoke/un-revoke any share and reset view counts.
DROP POLICY IF EXISTS "Allow public to update share tracking" ON shares;

-- ============================================================================
-- TOKEN-GATED ACCESS FUNCTIONS
-- ============================================================================

-- Read a single share by its secret token. Enforces revocation, expiry and
-- max views server-side. Does NOT increment counters (so a password prompt
-- can be shown without burning a view).
CREATE OR REPLACE FUNCTION get_share_by_token(p_token TEXT)
RETURNS SETOF shares
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
    SELECT *
    FROM shares
    WHERE share_token = p_token
      AND NOT revoked
      AND (expires_at IS NULL OR expires_at > NOW())
      AND (max_views IS NULL OR view_count < max_views);
$$;

-- Record a successful access: atomic view-count increment, access log,
-- and one-time-access revocation. Returns true when recorded.
CREATE OR REPLACE FUNCTION record_share_access(p_token TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_id UUID;
BEGIN
    UPDATE shares
    SET view_count = COALESCE(view_count, 0) + 1,
        last_accessed_at = NOW(),
        revoked = CASE WHEN one_time_access THEN TRUE ELSE revoked END,
        revoked_at = CASE WHEN one_time_access THEN NOW() ELSE revoked_at END
    WHERE share_token = p_token
      AND NOT revoked
      AND (expires_at IS NULL OR expires_at > NOW())
      AND (max_views IS NULL OR view_count < max_views)
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        RETURN FALSE;
    END IF;

    INSERT INTO share_access_logs (share_id, accessed_at, access_granted)
    VALUES (v_id, NOW(), TRUE);

    RETURN TRUE;
END;
$$;

-- ============================================================================
-- GRANTS
-- ============================================================================

REVOKE ALL ON FUNCTION get_share_by_token(TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION record_share_access(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_share_by_token(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION record_share_access(TEXT) TO anon, authenticated;

COMMIT;
