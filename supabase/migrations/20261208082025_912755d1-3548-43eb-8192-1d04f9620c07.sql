
-- Product exchange request (server-side price + balance check)
CREATE OR REPLACE FUNCTION public.request_product_exchange(p_product_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_user uuid := auth.uid(); v_p public.products%ROWTYPE; v_pts int; v_id uuid;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Non authentifié'; END IF;
  SELECT * INTO v_p FROM public.products WHERE id = p_product_id AND active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Produit indisponible'; END IF;
  IF COALESCE(v_p.stock,0) <= 0 THEN RAISE EXCEPTION 'Rupture de stock'; END IF;
  SELECT COALESCE(points,0) INTO v_pts FROM public.users WHERE id = v_user;
  IF v_pts < v_p.points_cost THEN RAISE EXCEPTION 'Solde LVP insuffisant'; END IF;
  IF EXISTS (SELECT 1 FROM public.exchange_requests WHERE user_id=v_user AND product_id=p_product_id AND status='pending') THEN
    RAISE EXCEPTION 'Une demande est déjà en attente pour ce produit'; END IF;
  INSERT INTO public.exchange_requests (user_id, type, product_id, amount_points, status)
  VALUES (v_user, 'product', p_product_id, v_p.points_cost, 'pending') RETURNING id INTO v_id;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.request_product_exchange(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.request_product_exchange(uuid) TO authenticated;

-- Support tickets
CREATE OR REPLACE FUNCTION public.submit_support_ticket(p_subject text, p_message text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_user uuid := auth.uid(); v_to uuid; v_id uuid;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Non authentifié'; END IF;
  IF length(trim(coalesce(p_message,''))) < 5 THEN RAISE EXCEPTION 'Message trop court'; END IF;
  SELECT user_id INTO v_to FROM public.admin_accreditations WHERE accreditation='support' LIMIT 1;
  IF v_to IS NULL THEN SELECT user_id INTO v_to FROM public.admin_accreditations WHERE accreditation='general' LIMIT 1; END IF;
  IF v_to IS NULL THEN RAISE EXCEPTION 'Support indisponible'; END IF;
  INSERT INTO public.messages (sender_id, recipient_id, content, type)
  VALUES (v_user, v_to, left('['||coalesce(nullif(trim(p_subject),''),'Support')||'] '||trim(p_message), 4000), 'support')
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.submit_support_ticket(text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.submit_support_ticket(text, text) TO authenticated;

CREATE POLICY "Support admins view tickets" ON public.messages FOR SELECT TO authenticated
USING (public.has_accreditation(auth.uid(), 'support'));
CREATE POLICY "Support admins mark read" ON public.messages FOR UPDATE TO authenticated
USING (public.has_accreditation(auth.uid(), 'support')) WITH CHECK (public.has_accreditation(auth.uid(), 'support'));

-- Proofs: members cannot self-verify
DROP POLICY IF EXISTS completions_update_own ON public.task_completions;
CREATE OR REPLACE FUNCTION public.force_pending_completion()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.is_admin() THEN
    NEW.status := 'pending'; NEW.verified_at := NULL; NEW.verified_by := NULL;
    SELECT reward_vuc INTO NEW.vuc_earned FROM public.social_tasks WHERE id = NEW.task_id;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_force_pending_completion ON public.task_completions;
CREATE TRIGGER trg_force_pending_completion BEFORE INSERT ON public.task_completions
FOR EACH ROW EXECUTE FUNCTION public.force_pending_completion();

-- Advertisers cannot self-approve
CREATE OR REPLACE FUNCTION public.prevent_self_approval()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF public.is_admin() THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.approved := false; NEW.status := 'pending';
  ELSE
    NEW.approved := OLD.approved;
    IF NEW.status = 'active' AND OLD.status IS DISTINCT FROM 'active' AND NOT COALESCE(OLD.approved,false) THEN
      NEW.status := OLD.status;
    END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_ads_no_self_approval ON public.ads;
CREATE TRIGGER trg_ads_no_self_approval BEFORE INSERT OR UPDATE ON public.ads FOR EACH ROW EXECUTE FUNCTION public.prevent_self_approval();
DROP TRIGGER IF EXISTS trg_social_tasks_no_self_approval ON public.social_tasks;
CREATE TRIGGER trg_social_tasks_no_self_approval BEFORE INSERT OR UPDATE ON public.social_tasks FOR EACH ROW EXECUTE FUNCTION public.prevent_self_approval();
REVOKE EXECUTE ON FUNCTION public.prevent_self_approval() FROM public, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.force_pending_completion() FROM public, anon, authenticated;
