import React, { useState, useEffect, useCallback, useMemo } from 'react';
import { variables, authHeaders } from '../Variable';
import { useCurrentUser } from '../AuthContext';
import { useLookup } from '../LookupContext';
import { usePermission } from '../PermissionContext';

/**
 * Unit picker for a line that has an item.
 *  - every unit can be chosen, but a unit with no conversion to the item's own unit is BLOCKED:
 *    the picker says "the item unit is ROLL, there is no conversion from MTR" and asks for the conversion first
 *  - a user with the item EDIT right enters the conversion on the spot (either direction), then the unit is used
 *  - sets the item's own unit when the item changes (setDefault)
 * Props: itemId, uomId, onChange({ uomId (string), uomName }), className, setDefault,
 *        itemUnitOnly (issue request: the database accepts the item's own unit only)
 *        lockedReason (text: the unit follows another document and cannot be changed here)
 */
const ItemUomField = ({ itemId, uomId, onChange, className = 'prd-lf-input', setDefault = true, itemUnitOnly = false, lockedReason = '' }) => {
    const currentUser = useCurrentUser();
    const { lookups } = useLookup();
    const uoms = useMemo(() => lookups.uoms || [], [lookups.uoms]);
    const { canDo } = usePermission();
    const canAddConv = canDo('/items', 'EDIT');

    const [allowed, setAllowed] = useState(null);   // units that may be used: [{ id, name }] ; null = no item
    const [base,    setBase]    = useState(null);   // { id, name }
    const [box,     setBox]     = useState(null);   // { fromId, perFrom, perBase, busy, err }

    const load = useCallback(async (id, keepUomId) => {
        if (!id) { setAllowed(null); setBase(null); return null; }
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
            (itemUnitOnly ? [] : Array.isArray(conv) ? conv : [])
                .filter(c => c.toUomId === baseId && c.isActive !== false)
                .forEach(c => { if (!opts.some(o => o.id === c.fromUomId)) opts.push({ id: c.fromUomId, name: c.fromUomCode }); });
            // a saved line keeps its own unit
            if (keepUomId && !opts.some(o => String(o.id) === String(keepUomId))) {
                const u = uoms.find(x => String(x.id) === String(keepUomId));
                if (u) opts.push({ id: u.id, name: u.name });
            }
            setAllowed(opts);
            const b = baseId ? { id: baseId, name: def.baseUomCode } : null;
            setBase(b);
            return b;
        } catch { setAllowed(null); return null; }
    }, [uoms, itemUnitOnly]);

    // when the item changes: load its units; a new line (no unit yet) gets the item's own unit
    useEffect(() => {
        setBox(null);
        load(itemId, uomId).then(b => {
            if (b && setDefault && !uomId) onChange({ uomId: String(b.id), uomName: b.name || '' });
        });
    }, [itemId]);  // eslint-disable-line react-hooks/exhaustive-deps

    // stored name (as before) and shown code (the same everywhere, e.g. MTR)
    const unitName = id => uoms.find(u => String(u.id) === String(id))?.name || allowed?.find(o => String(o.id) === String(id))?.name || '';
    const unitCode = id => uoms.find(u => String(u.id) === String(id))?.code || allowed?.find(o => String(o.id) === String(id))?.name || '';

    const pick = (id) => {
        if (!id) { onChange({ uomId: '', uomName: '' }); return; }
        if (!allowed || allowed.some(o => String(o.id) === String(id))) {
            setBox(null);
            onChange({ uomId: String(id), uomName: unitName(id) });
            return;
        }
        // BLOCKED: no conversion from this unit to the item's own unit
        setBox({ fromId: String(id), perFrom: '', perBase: '', busy: false, err: '' });
    };

    const saveConversion = async () => {
        const a = Number(box.perFrom);   // 1 <from> = a <base>
        const b = Number(box.perBase);   // 1 <base> = b <from>
        const factor = a > 0 ? a : (b > 0 ? 1 / b : 0);
        if (!(factor > 0)) { setBox(x => ({ ...x, err: 'Enter one of the two numbers (above zero).' })); return; }
        setBox(x => ({ ...x, busy: true, err: '' }));
        try {
            const res = await fetch(`${variables.API_URL}item/${itemId}/uom-conversions`, {
                method: 'POST', headers: authHeaders(),
                body: JSON.stringify({ conversionId: 0, fromUomId: Number(box.fromId), toUomId: base.id,
                                       conversionFactor: Number(factor.toFixed(6)), isActive: true, createdBy: currentUser }),
            });
            const d = await res.json().catch(() => ({}));
            if (!res.ok) { setBox(x => ({ ...x, busy: false, err: d.message || 'Not saved.' })); return; }
            const name = unitName(box.fromId);
            await load(itemId, box.fromId);
            onChange({ uomId: String(box.fromId), uomName: name });
            setBox(null);
        } catch { setBox(x => ({ ...x, busy: false, err: 'Network error.' })); }
    };

    const fromName = box ? unitCode(box.fromId) : '';
    const noConv = u => allowed && !allowed.some(o => String(o.id) === String(u.id));
    if (lockedReason) return (
        <>
            <select className={className} name="uomId" value={uomId || ''} disabled
                style={{ background: '#f1f5f9', color: '#64748b', cursor: 'not-allowed' }} title={lockedReason}>
                <option value={uomId || ''}>{unitCode(uomId) || '—'}</option>
            </select>
            <div style={{ fontSize: 11, color: '#64748b', marginTop: 2 }}>{lockedReason}</div>
        </>
    );
    return (
        <>
            <select className={className} name="uomId" value={uomId || ''} onChange={e => pick(e.target.value)}>
                <option value="">— UOM —</option>
                {(allowed || []).map(u => <option key={'a' + u.id} value={u.id}>{unitCode(u.id)}</option>)}
                {allowed && <option disabled>{itemUnitOnly ? '── not allowed here ──' : '── needs a conversion ──'}</option>}
                {uoms.filter(u => !allowed || noConv(u)).map(u => <option key={u.id} value={u.id}>{u.code ? `${u.code} – ${u.name}` : u.name}</option>)}
            </select>
            {base && (
                <div style={{ fontSize: 11, color: '#64748b', marginTop: 2 }}>
                    {itemUnitOnly ? <>Stock is requested in the item unit only.</> : <>Item unit: <strong>{base.name}</strong></>}
                    {uomId && String(uomId) !== String(base.id) && <> · stocks as {base.name}</>}
                </div>
            )}
            {box && base && itemUnitOnly && (
                <div style={{ marginTop: 6, padding: 8, border: '1px solid #fca5a5', borderRadius: 6, background: '#fef2f2', fontSize: 12, maxWidth: 320 }}>
                    <div style={{ color: '#b91c1c', fontWeight: 600, marginBottom: 4 }}>The item unit is {base.name}. This document works in the item unit only, so {fromName} cannot be used.</div>
                    <button type="button" onClick={() => setBox(null)} style={{ cursor: 'pointer' }}>OK</button>
                </div>
            )}
            {box && base && !itemUnitOnly && (
                <div style={{ marginTop: 6, padding: 8, border: '1px solid #fca5a5', borderRadius: 6, background: '#fef2f2', fontSize: 12, maxWidth: 320 }}>
                    <div style={{ color: '#b91c1c', fontWeight: 600, marginBottom: 4 }}>
                        The item unit is {base.name}. There is no conversion from {fromName}, so {fromName} cannot be used yet.
                    </div>
                    {canAddConv ? (
                        <>
                            <div style={{ marginBottom: 4 }}>Enter the conversion (one of the two), then {fromName} can be used:</div>
                            <div style={{ margin: '3px 0' }}>
                                1 {base.name} =
                                <input className={className} type="number" min="0" step="any" style={{ width: 80, margin: '0 4px', display: 'inline-block' }}
                                    value={box.perBase} onChange={e => setBox(x => ({ ...x, perBase: e.target.value, perFrom: '' }))} /> {fromName}
                            </div>
                            <div style={{ margin: '3px 0' }}>
                                or 1 {fromName} =
                                <input className={className} type="number" min="0" step="any" style={{ width: 80, margin: '0 4px', display: 'inline-block' }}
                                    value={box.perFrom} onChange={e => setBox(x => ({ ...x, perFrom: e.target.value, perBase: '' }))} /> {base.name}
                            </div>
                            {box.err && <div style={{ color: '#dc2626', margin: '4px 0' }}>{box.err}</div>}
                            <button type="button" disabled={box.busy} onClick={saveConversion} style={{ marginRight: 6, cursor: 'pointer' }}>{box.busy ? 'Saving…' : 'Save conversion and use ' + fromName}</button>
                            <button type="button" disabled={box.busy} onClick={() => setBox(null)} style={{ cursor: 'pointer' }}>Keep {base.name}</button>
                        </>
                    ) : (
                        <>
                            <div>Use {base.name}, or ask a user who can edit items to add the conversion on the item page.</div>
                            <button type="button" onClick={() => setBox(null)} style={{ marginTop: 4, cursor: 'pointer' }}>OK</button>
                        </>
                    )}
                </div>
            )}
        </>
    );
};

export default ItemUomField;
