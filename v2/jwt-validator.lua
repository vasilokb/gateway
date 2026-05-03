-- ============================================
-- JWT Validator for OpenResty API Gateway
-- Demonstrates Auth Offloading pattern
-- ============================================

local _M = {}

function _M.validate_jwt()
    local auth_header = ngx.var.http_Authorization
    
    if not auth_header then
        ngx.status = 401
        ngx.header.content_type = "application/json"
        ngx.say('{"error": "Missing Authorization header"}')
        ngx.exit(401)
        return
    end
    
    -- Extract Bearer token
    local token = auth_header:match("Bearer%s+(.+)")
    if not token then
        ngx.status = 401
        ngx.header.content_type = "application/json"
        ngx.say('{"error": "Invalid token format"}')
        ngx.exit(401)
        return
    end
    
    -- Demo: accept any token starting with "demo-" or "valid-"
    -- In production: verify JWT signature, expiry, claims
    if token:match("^demo%-") or token:match("^valid%-") or token == "test-token" then
        -- Extract user info from token (demo)
        ngx.req.set_header("X-User-ID", "user-from-jwt")
        ngx.req.set_header("X-User-Role", "admin")
        ngx.req.set_header("X-Auth-Status", "authenticated")
        return
    end
    
    ngx.status = 403
    ngx.header.content_type = "application/json"
    ngx.say('{"error": "Invalid or expired token"}')
    ngx.exit(403)
end

return _M
