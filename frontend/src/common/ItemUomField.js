import React, { useState, useEffect, useCallback, useMemo } from 'react';
import { variables, authHeaders } from '../Variable';
import { useCurrentUser } from '../AuthContext';
import { useLookup } from '../LookupContext';
import { usePermission } from '../PermissionContext';

/**
 * Unit picker for a line that has an item.
 *  - lists only the item's own unit + units that already have a conversion to it
 *  - sets the item's own unit when the item changes (setDefault)
 *  - lets a user with the item EDIT right add a conversion on the spot
 * Props: itemId, uomId, uomName, onChange({ uomId (string), uomName }), className, name, setDefault
 */
const ItemUomField = ({ itemId, uomId, onChange, className = 'prd-lf-input', setDefault = true }) => {
    const currentUser = useCurrentUser();
    const { lookups } = useLookup();
    const uoms = useMemo(() => lookups.uoms || [], [lookups.uoms]);
    const { canDo } = usePermission();
    const canAddConv = canDo('/items', 'EDIT');

    const [options, setOptions] = useState(null);   // null = no item chosen
    const [base,    setBase]    = useState(null);   // { id, name }
    const [box,     setBox]     = useState(null);   // { fromId, factor, busy, err }

    const load = useCallback(async (id, keepUomId) => {
        if (!id) { setOptions(null); setBase(null); return null; }
        try {
            const [defRes, convRes] = await Promise.all([
                fetch(`${variables.API_URL}bom/item-defaults/${id}`, { headers: authHeaders() }),
                fetch(`${variables.API_URL}item/${id}/uom-conversions`, { headers: authHeaders() }),
            ]);
            const def  = defRes.ok  ? await defRes.json()  : {};
            const conv = convRes.ok ? await convRes.json() : [];
            const baseId = def.baseUomId;
            const opts = [];
            if (baseId) opts.push({ id: baseId, name: def.baseUomCode });
            (Array.isArray(conv) ? conv : [])
                .filter(c => c.toUomId === baseId && c.isActive !== false)
                .forEach(c => { if (!opts.some(o => o.id === c.fromUomId)) opts.push({ id: c.fromUomId, name: c.fromUomCode }); });
            // a saved line keeps showing its own unit
            if (keepUomId && !opts.some(o => String(o.id) === String(keepUomId))) {
                const u = uoms.find(x => String(x.id) === String(keepUomId));
                if (u) opts.push({ id: u.id, name: u.name });
            }
            setOptions(opts);
            const b = baseId ? { id: baseId, name: def.baseUomCode } : null;
            setBase(b);
            return b;
        } catch { setOptions(null); return null; }
    }, [uoms]);

    // when the item changes: load its units; a new line (no unit yet) gets the item's own unit
    useEffect(() => {
        setBox(null);
        load(itemId, uomId).then(b => {
            if (b && setDefault && !uomId) onChange({ uomId: String(b.id), uomName: b.name || '' });
        });
    }, [itemId]);  // eslint-disable-line react-hooks/exhaustive-deps

    const saveConversion = async () => {
        const factor = Number(box?.factor);
        if (!box?.fromId) { setBox(b => ({ ...b, err: 'Choose the unit.' })); return; }
        if (!(factor > 0)) { setBox(b => ({ ...b, err: `Enter how many ${base?.name || ''} are in 1 unit (above zero).` })); return; }
        setBox(b => ({ ...b, busy: true, err: '' }));
        try {
            const res = await fetch(`${variables.API_URL}item/${itemId}/uom-conversions`, {
                method: 'POST', headers: authHeaders(),
                body: JSON.stringify({ conversionId: 0, fromUomId: Number(box.fromId), toUomId: base.id, conversionFactor: factor, isActive: true, createdBy: currentUser }),
            });
            const d = await res.json().catch(() => ({}));
            if (!res.ok) { setBox(b => ({ ...b, busy: false, err: d.message || 'Not saved.' })); return; }
            const u = uoms.find(x => String(x.id) === String(box.fromId));
            await load(itemId, box.fromId);
            onChange({ uomId: String(box.fromId), uomName: u?.name || '' });
            setBox(null);
        } catch { setBox(b => ({ ...b, busy: false, err: 'Network error.' })); }
    };

    const list = options || uoms;
    return (
        <>
            <select className={className} name="uomId" value={uomId || ''}
                onChange={e => { const u = list.find(x => String(x.id) === e.target.value); onChange({ uomId: e.target.value, uomName: u?.name || '' }); }}>
                <option value="">— UOM —</option>
                {list.map(u => <option key={u.id} value={u.id}>{u.name}</option>)}
            </select>
            {base && uomId && String(uomId) !== String(base.id) && (
                <div style={{ fontSize: 11, color: '#64748b', marginTop: 2 }}>→ stocks as {base.name}</div>
            )}
            {options && base && canAddConv && !box && (
                <button type="button" style={{ marginTop: 4, fontSize: 11, cursor: 'pointer' }}
                    onClick={() => setBox({ fromId: '', factor: '', busy: false, err: '' })}>+ Another unit for this item</button>
            )}
            {box && base && (
                <div style={{ marginTop: 6, padding: 8, border: '1px solid #cbd5e1', borderRadius: 6, background: '#f8fafc', fontSize: 12 }}>
                    <div style={{ marginBottom: 4 }}>How does this unit relate to <strong>{base.name}</strong>?</div>
                    <select className={className} value={box.fromId} onChange={e => setBox(b => ({ ...b, fromId: e.target.value }))}>
                        <option value="">— Unit —</option>
                        {uoms.filter(u => !options.some(o => String(o.id) === String(u.id))).map(u => <option key={u.id} value={u.id}>{u.name}</option>)}
                    </select>
                    <div style={{ margin: '4px 0' }}>
                        1 {uoms.find(u => String(u.id) === String(box.fromId))?.name || 'unit'} =
                        <input className={className} type="number" min="0" step="any" style={{ width: 90, margin: '0 4px', display: 'inline-block' }}
                            value={box.factor} onChange={e => setBox(b => ({ ...b, factor: e.target.value }))} /> {base.name}
                    </div>
                    {box.err && <div style={{ color: '#dc2626', marginBottom: 4 }}>{box.err}</div>}
                    <button type="button" disabled={box.busy} onClick={saveConversion} style={{ marginRight: 6, cursor: 'pointer' }}>{box.busy ? 'Saving…' : 'Save unit'}</button>
                    <button type="button" disabled={box.busy} onClick={() => setBox(null)} style={{ cursor: 'pointer' }}>Cancel</button>
                </div>
            )}
        </>
    );
};

export default ItemUomField;
