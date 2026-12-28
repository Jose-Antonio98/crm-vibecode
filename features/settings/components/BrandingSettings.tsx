'use client';

import React, { useEffect, useState } from 'react';
import { ImagePlus, Loader2, Save, Trash2 } from 'lucide-react';
import { useAuth } from '@/context/AuthContext';
import { supabase } from '@/lib/supabase';
import { useToast } from '@/context/ToastContext';

const BUCKET = 'organization-branding';
const MAX_LOGO_BYTES = 2 * 1024 * 1024;
const ALLOWED_TYPES = ['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml'];

export function BrandingSettings() {
  const { organizationId } = useAuth();
  const { addToast } = useToast();
  const [companyName, setCompanyName] = useState('');
  const [logoUrl, setLogoUrl] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    let active = true;
    async function load() {
      if (!supabase || !organizationId) {
        setLoading(false);
        return;
      }
      const { data, error } = await supabase
        .from('organization_settings')
        .select('company_name, logo_url')
        .eq('organization_id', organizationId)
        .maybeSingle();
      if (!active) return;
      if (error) {
        addToast('Não foi possível carregar a identidade visual.', 'error');
      } else {
        setCompanyName(data?.company_name ?? '');
        setLogoUrl(data?.logo_url ?? '');
      }
      setLoading(false);
    }
    void load();
    return () => { active = false; };
  }, [organizationId, addToast]);

  const save = async () => {
    if (!supabase || !organizationId) return;
    if (file && (!ALLOWED_TYPES.includes(file.type) || file.size > MAX_LOGO_BYTES)) {
      addToast('Use PNG, JPG, WEBP ou SVG de até 2 MB.', 'error');
      return;
    }

    setSaving(true);
    try {
      let nextLogoUrl = logoUrl.trim() || null;
      if (file) {
        const extension = file.name.split('.').pop()?.toLowerCase() || 'png';
        const safeExtension = ['png', 'jpg', 'jpeg', 'webp', 'svg'].includes(extension) ? extension : 'png';
        const objectPath = `${organizationId}/logo-${Date.now()}.${safeExtension}`;
        const { error: uploadError } = await supabase.storage
          .from(BUCKET)
          .upload(objectPath, file, { upsert: true, contentType: file.type });
        if (uploadError) throw uploadError;
        nextLogoUrl = supabase.storage.from(BUCKET).getPublicUrl(objectPath).data.publicUrl;
      }

      const { error } = await supabase
        .from('organization_settings')
        .upsert({
          organization_id: organizationId,
          company_name: companyName.trim() || null,
          logo_url: nextLogoUrl,
          updated_at: new Date().toISOString(),
        }, { onConflict: 'organization_id' });
      if (error) throw error;

      setLogoUrl(nextLogoUrl ?? '');
      setFile(null);
      addToast('Identidade visual atualizada.', 'success');
      window.dispatchEvent(new Event('organization-branding-updated'));
    } catch (error) {
      console.error('[BrandingSettings] save failed:', error);
      addToast('Não foi possível salvar a identidade visual.', 'error');
    } finally {
      setSaving(false);
    }
  };

  if (loading) {
    return <div className="mb-8 flex items-center gap-2 text-sm text-slate-500"><Loader2 className="h-4 w-4 animate-spin" /> Carregando identidade visual...</div>;
  }

  return (
    <section className="mb-10 rounded-2xl border border-slate-200 bg-white p-6 dark:border-white/10 dark:bg-white/5">
      <div className="mb-4">
        <h3 className="text-lg font-semibold text-slate-900 dark:text-white">Identidade visual</h3>
        <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
          Personalize o nome e a logo exibidos na instalação do CRM.
        </p>
      </div>

      <label className="mb-2 block text-sm font-medium text-slate-700 dark:text-slate-300" htmlFor="crm-company-name">
        Nome exibido
      </label>
      <input
        id="crm-company-name"
        value={companyName}
        onChange={(event) => setCompanyName(event.target.value)}
        maxLength={60}
        placeholder="Ex.: Minha Empresa"
        className="mb-5 w-full max-w-md rounded-lg border border-slate-300 bg-transparent px-3 py-2 text-sm text-slate-900 outline-none focus:border-primary-500 dark:border-white/15 dark:text-white"
      />

      <div className="mb-5 flex flex-wrap items-center gap-4">
        {logoUrl ? (
          <img src={logoUrl} alt="Logo atual" className="h-14 max-w-48 rounded-lg border border-slate-200 bg-white object-contain p-2 dark:border-white/10" />
        ) : (
          <div className="flex h-14 w-14 items-center justify-center rounded-lg border border-dashed border-slate-300 text-slate-400 dark:border-white/20">
            <ImagePlus className="h-6 w-6" />
          </div>
        )}
        <div className="flex flex-col gap-2">
          <label className="inline-flex cursor-pointer items-center gap-2 rounded-lg border border-slate-300 px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 dark:border-white/15 dark:text-slate-200 dark:hover:bg-white/5">
            <ImagePlus className="h-4 w-4" />
            Escolher logo
            <input
              type="file"
              accept="image/png,image/jpeg,image/webp,image/svg+xml"
              className="sr-only"
              onChange={(event) => setFile(event.target.files?.[0] ?? null)}
            />
          </label>
          {file && <span className="max-w-64 truncate text-xs text-slate-500">{file.name}</span>}
          {logoUrl && (
            <button type="button" onClick={() => { setLogoUrl(''); setFile(null); }} className="inline-flex items-center gap-1 text-left text-xs text-red-600 hover:underline">
              <Trash2 className="h-3 w-3" /> Remover logo
            </button>
          )}
        </div>
      </div>
      <p className="mb-4 text-xs text-slate-500">Formatos: PNG, JPG, WEBP ou SVG. Tamanho máximo: 2 MB.</p>

      <button
        type="button"
        onClick={() => void save()}
        disabled={saving}
        className="inline-flex items-center gap-2 rounded-lg bg-primary-600 px-4 py-2 text-sm font-medium text-white hover:bg-primary-700 disabled:cursor-not-allowed disabled:opacity-60"
      >
        {saving ? <Loader2 className="h-4 w-4 animate-spin" /> : <Save className="h-4 w-4" />}
        Salvar identidade visual
      </button>
    </section>
  );
}
