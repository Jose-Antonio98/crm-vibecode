ALTER TABLE public.contacts
  ADD COLUMN IF NOT EXISTS whatsapp_phone text;

COMMENT ON COLUMN public.contacts.whatsapp_phone IS
  'Número de WhatsApp confirmado, armazenado em formato internacional E.164. A aplicação gera o link wa.me a partir deste campo.';
