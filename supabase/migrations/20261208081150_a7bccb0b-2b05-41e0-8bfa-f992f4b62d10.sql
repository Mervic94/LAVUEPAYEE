CREATE OR REPLACE FUNCTION public.admin_accreditation_for(_email text)
RETURNS public.admin_accreditation LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT CASE LOWER(_email)
    WHEN 'melvicsotch@gmail.com' THEN 'general'::public.admin_accreditation
    WHEN 'victorsotch@gmail.com' THEN 'finance'
    WHEN 'cmsprojetceeb@gmail.com' THEN 'proofs'
    WHEN 'nettos.sotch@gmail.com' THEN 'support'
    WHEN 'vicsotchenou@gmail.com' THEN 'moderation'
    ELSE NULL END;
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_role text;
  v_base text;
  v_username text;
BEGIN
  IF public.admin_accreditation_for(NEW.email) IS NOT NULL THEN
    v_role := 'admin';
  ELSE
    v_role := CASE WHEN NEW.raw_user_meta_data->>'account_type' = 'advertiser' THEN 'advertiser' ELSE 'consumer' END;
  END IF;

  v_base := LOWER(REGEXP_REPLACE(COALESCE(NULLIF(NEW.raw_user_meta_data->>'username',''), SPLIT_PART(COALESCE(NEW.email, NEW.phone, 'membre'), '@', 1)), '[^a-zA-Z0-9_.]', '', 'g'));
  IF v_base = '' THEN v_base := 'membre'; END IF;
  v_username := v_base;
  WHILE EXISTS (SELECT 1 FROM public.users WHERE username = v_username)
     OR EXISTS (SELECT 1 FROM public.profiles WHERE username = v_username) LOOP
    v_username := v_base || '_' || substr(md5(random()::text), 1, 4);
  END LOOP;

  BEGIN
    INSERT INTO public.users (id, username, email, first_name, last_name, avatar_url, points, role, status)
    VALUES (NEW.id, v_username, NEW.email,
      COALESCE(NEW.raw_user_meta_data->>'first_name', SPLIT_PART(NEW.raw_user_meta_data->>'full_name',' ',1), ''),
      COALESCE(NEW.raw_user_meta_data->>'last_name', ''),
      COALESCE(NEW.raw_user_meta_data->>'avatar_url', ''), 0, v_role, 'active')
    ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email, updated_at = now();
  EXCEPTION WHEN OTHERS THEN RAISE LOG 'handle_new_user users %: %', NEW.email, SQLERRM; END;

  BEGIN
    INSERT INTO public.profiles (id, username, email, first_name, last_name, avatar_url)
    VALUES (NEW.id, v_username, NEW.email,
      COALESCE(NEW.raw_user_meta_data->>'first_name', ''), COALESCE(NEW.raw_user_meta_data->>'last_name', ''),
      COALESCE(NEW.raw_user_meta_data->>'avatar_url', ''))
    ON CONFLICT (id) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN RAISE LOG 'handle_new_user profiles %: %', NEW.email, SQLERRM; END;

  BEGIN
    INSERT INTO public.wallets (user_id) VALUES (NEW.id) ON CONFLICT (user_id) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN RAISE LOG 'handle_new_user wallets %: %', NEW.email, SQLERRM; END;

  BEGIN
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, v_role::public.app_role)
    ON CONFLICT (user_id, role) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN RAISE LOG 'handle_new_user roles %: %', NEW.email, SQLERRM; END;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.assign_admin_accreditation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_acc public.admin_accreditation := public.admin_accreditation_for(NEW.email);
BEGIN
  IF v_acc IS NOT NULL THEN
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'admin') ON CONFLICT (user_id, role) DO NOTHING;
    INSERT INTO public.admin_accreditations (user_id, accreditation) VALUES (NEW.id, v_acc) ON CONFLICT (user_id, accreditation) DO NOTHING;
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE LOG 'assign_admin_accreditation error for %: %', NEW.email, SQLERRM;
  RETURN NEW;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.assign_admin_accreditation() FROM PUBLIC, anon, authenticated;

-- Réaligner les comptes existants
DELETE FROM public.admin_accreditations aa USING auth.users u
WHERE aa.user_id = u.id AND public.admin_accreditation_for(u.email) IS NOT NULL
  AND aa.accreditation <> public.admin_accreditation_for(u.email);

INSERT INTO public.admin_accreditations (user_id, accreditation)
SELECT id, public.admin_accreditation_for(email) FROM auth.users
WHERE public.admin_accreditation_for(email) IS NOT NULL
ON CONFLICT (user_id, accreditation) DO NOTHING;

DELETE FROM public.user_roles ur USING auth.users u
WHERE ur.user_id = u.id AND public.admin_accreditation_for(u.email) IS NOT NULL AND ur.role <> 'admin';

INSERT INTO public.user_roles (user_id, role)
SELECT id, 'admin' FROM auth.users WHERE public.admin_accreditation_for(email) IS NOT NULL
ON CONFLICT (user_id, role) DO NOTHING;

UPDATE public.users SET role = 'admin' WHERE public.admin_accreditation_for(email) IS NOT NULL;

INSERT INTO public.user_roles (user_id, role)
SELECT u.id, CASE WHEN u.role = 'advertiser' THEN 'advertiser'::public.app_role ELSE 'consumer'::public.app_role END
FROM public.users u
WHERE NOT EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_id = u.id)
ON CONFLICT (user_id, role) DO NOTHING;