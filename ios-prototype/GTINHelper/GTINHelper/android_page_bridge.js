(function() {
  'use strict';

  if (window.gtinAndroidBridgeLoaded) return;
  window.gtinAndroidBridgeLoaded = true;

  const log = (msg) => {
    console.log('[GTIN Android] ' + msg);
    if (window.AndroidGtinHelper) window.AndroidGtinHelper.log(msg);
  };

  const toast = (msg) => {
    console.log('[GTIN Android toast] ' + msg);
    if (window.AndroidGtinHelper) window.AndroidGtinHelper.toast(msg);
  };

  function getSettings() {
    try {
      const raw = window.AndroidGtinHelper ? window.AndroidGtinHelper.getSettingsJson() : '{}';
      return JSON.parse(raw);
    } catch (e) {
      log('settings parse error: ' + e.message);
      return {};
    }
  }

  function getBase() {
    try {
      const raw = window.AndroidGtinHelper ? window.AndroidGtinHelper.getBaseJson() : '{}';
      return JSON.parse(raw);
    } catch (e) {
      log('base parse error: ' + e.message);
      return {};
    }
  }

  function visible(e) {
    return e && e.isConnected && e.getClientRects().length > 0 &&
      getComputedStyle(e).visibility !== 'hidden' && getComputedStyle(e).display !== 'none' &&
      !e.closest('[aria-hidden="true"],[inert]');
  }

  function queryAll(selector) {
    if (!selector) return [];
    const parts = selector.split(',').map(s => s.trim()).filter(Boolean);
    for (const part of parts) {
      try {
        const list = document.querySelectorAll(part);
        const vis = Array.from(list).filter(visible);
        if (vis.length) return vis;
      } catch (e) {
        log('Bad selector: ' + part);
      }
    }
    return [];
  }

  function queryOne(selector) {
    const all = queryAll(selector);
    return all[0] || null;
  }

  const sleep = ms => new Promise(r => setTimeout(r, ms));

  function normalizeName(name) {
    return (name || '')
      .toLowerCase()
      .replace(/ё/g, 'е')
      .replace(/[\u2013\u2014]/g, '-')
      .replace(/,/g, '.')
      .replace(/[^a-z0-9а-я\s\-.]/gi, ' ')
      .replace(/\s+/g, ' ')
      .trim();
  }

  function quantity(text) {
    const raw = String(text).trim();
    if (!raw) return null;
    const digits = raw.replace(/[\s\u00a0\u202f]/gu, '');
    if (!/^[0-9]+$/.test(digits)) return null;
    return digits.replace(/^0+(?=\d)/, '');
  }

  function findGtin(base, name) {
    const key = normalizeName(name);
    if (!key) return null;
    if (base[key]) return base[key];
    for (const k in base) {
      if (k.includes(key) || key.includes(k)) return base[k];
    }
    return null;
  }

  async function waitForCard(name, settings, timeoutMs = 5000) {
    const productNameSel = settings.nameSelector || '[data-test-id="productName"]';
    const gtinInputSel = settings.gtinInputSelector || 'input[inputmode="numeric"][type="text"]';
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      const cards = queryAll(productNameSel);
      const inputs = queryAll(gtinInputSel);
      if (cards.length === 1 && inputs.length >= 1) {
        const cardName = cards[0].textContent.trim();
        if (!name || normalizeName(cardName) === normalizeName(name)) {
          return true;
        }
      }
      await sleep(300);
    }
    return false;
  }

  function findButtonByText(pattern) {
    if (!pattern) return null;
    const regex = new RegExp(pattern, 'i');
    const buttons = queryAll('button');
    return buttons.find(b => regex.test(b.textContent.trim())) || null;
  }

  async function clickSave(settings) {
    const pattern = settings.saveButtonText || 'сохранить|сохр|save';
    const sel = settings.saveButtonSelector || 'button';
    let btn = null;
    if (pattern) btn = findButtonByText(pattern);
    if (!btn && sel) {
      const all = queryAll(sel);
      btn = all.find(b => /сохранить|сохр|save/i.test(b.textContent.trim())) || all[0] || null;
    }
    if (!btn) {
      log('Save button not found');
      return false;
    }
    btn.scrollIntoView({block: 'center'});
    await sleep(200);
    btn.click();
    log('Save button clicked: ' + btn.textContent.trim().slice(0, 40));
    return true;
  }

  async function waitForCardClose(settings, timeoutMs = 5000) {
    const productNameSel = settings.nameSelector || '[data-test-id="productName"]';
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      const cards = queryAll(productNameSel);
      if (cards.length === 0) return true;
      await sleep(300);
    }
    return false;
  }

  // Автовыбор «По объемно-сортовому учету» и «Далее» на экране выбора способа
  // наполнения (как в браузерном расширении). Если экрана выбора нет —
  // завершается сразу с false.
  async function pickVolumeSort(settings) {
    const waitMs = parseInt(settings.pickerWaitMs, 10) || 6000;
    const pollMs = parseInt(settings.pickerPollMs, 10) || 400;
    const cardDelayMs = parseInt(settings.pickerCardDelayMs, 10) || 2000;
    const nextDelayMs = parseInt(settings.pickerNextDelayMs, 10) || 1500;
    const pickers = () => Array.from(document.querySelectorAll('[data-test-id^="enrichmentSourcePicker_"]')).filter(visible);
    const nextButton = () => Array.from(document.querySelectorAll('button')).filter(visible)
      .find(b => /^\s*Далее\s*$/i.test(b.textContent) && !b.disabled &&
        b.getAttribute('aria-disabled') !== 'true');
    const deadline = Date.now() + waitMs;
    let clickedAt = 0;
    while (Date.now() < deadline) {
      const cards = pickers();
      if (!cards.length) return false;
      if (!clickedAt) {
        const card = cards.find(el => /объемно-сортов/i.test(el.textContent));
        if (!card) return false;
        card.click();
        clickedAt = Date.now();
        log('Выбран способ «По объемно-сортовому учету»');
      }
      const next = nextButton();
      if (Date.now() - clickedAt >= cardDelayMs && next) {
        next.click();
        log('Нажато «Далее» после выбора способа');
        await sleep(nextDelayMs);
        return true;
      }
      await sleep(pollMs);
    }
    return false;
  }

  async function fillAll() {
    const settings = getSettings();
    const base = getBase();
    log('settings: ' + JSON.stringify(settings));
    log('base entries: ' + Object.keys(base).length);

    // Если открыт экран выбора способа наполнения — выбираем объемно-сортовой
    // и жмём «Далее», затем продолжаем обычное заполнение.
    try {
      const picked = await pickVolumeSort(settings);
      if (picked) {
        log('Способ наполнения выбран автоматически');
        await sleep(1000);
      }
    } catch (e) {
      log('pickVolumeSort error (продолжаю): ' + e.message);
    }

    const rowSelector = settings.rowSelector || 'button[data-test-id^="documentPosition_"]';
    const rows = queryAll(rowSelector);
    log('rows found: ' + rows.length);

    if (!rows.length) {
      toast('Строки документа не найдены. Откройте документ УПД → Наполнение по ОСУ.');
      return {ok: false, error: 'no rows'};
    }

    let filled = 0;
    let skipped = 0;
    let errors = 0;

    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      const rawName = row.textContent.trim();
      const qtyText = row.querySelector(settings.qtySelector || '[data-test-id="quantityGoods"]')?.textContent || '';
      const qty = quantity(qtyText) || '1';
      const name = normalizeName(rawName);

      log('Row ' + (i + 1) + ': ' + rawName + ' qty=' + qty);

      if (!name) {
        skipped++;
        continue;
      }

      const match = findGtin(base, name);
      if (!match || !match.gtin) {
        log('No GTIN match for: ' + rawName);
        skipped++;
        continue;
      }

      // Кликаем на строку
      row.scrollIntoView({block: 'center'});
      await sleep(200);
      row.click();
      log('Clicked row ' + (i + 1));

      const cardOpened = await waitForCard(rawName, settings);
      if (!cardOpened) {
        log('Card did not open for row ' + (i + 1));
        errors++;
        continue;
      }

      try {
        // Сначала считываем данные из открытой карточки
        const card = await pageAction('preview', null);
        log('preview for row ' + (i + 1) + ': ' + JSON.stringify(card));
        if (card.error) {
          log('Preview error: ' + card.error);
          errors++;
          continue;
        }

        // Проверяем, что название в карточке совпадает со строкой
        if (normalizeName(card.name) !== name) {
          log('Name mismatch: row=' + rawName + ' card=' + card.name);
          errors++;
          continue;
        }

        const mult = parseInt(match.multiplier, 10) || 1;
        const codesQuantity = String(parseInt(card.quantity, 10) * mult);
        log('Filling gtin=' + match.gtin + ' codesQuantity=' + codesQuantity + ' mult=' + mult);

        const result = await pageAction('fill', {
          name: card.name,
          gtin: match.gtin,
          oldGtin: card.oldGtin,
          oldCodes: card.oldCodes,
          quantity: String(card.quantity),
          codesQuantity: codesQuantity,
          insertQuantity: true,
          saveAfterFirstQuantityAttempt: true,
          showLog: true
        });

        log('pageAction result for row ' + (i + 1) + ': ' + JSON.stringify(result));

        if (result.error) {
          log('Error: ' + result.error);
          errors++;
        } else {
          filled++;
          await sleep(300);
          await clickSave(settings);
        }
      } catch (e) {
        log('Exception: ' + e.message);
        errors++;
      }

      // Ждём закрытия карточки
      const closed = await waitForCardClose(settings, 5000);
      if (!closed) log('Card did not close for row ' + (i + 1));
      await sleep(parseInt(settings.delayMs, 10) || 800);
    }

    const msg = 'Заполнено: ' + filled + ', пропущено: ' + skipped + ', ошибок: ' + errors;
    toast(msg);
    return {ok: true, filled, skipped, errors};
  }

  // ---- Отправка в Диадок (как в браузерном расширении) ----
  // «Далее» → пауза → «Отправить в Диадок» → подтверждение «Заменить и
  // продолжить», если предупреждение появится.
  function clickTestButton(testId, fallbackId) {
    const wrap = document.querySelector('[data-test-id="' + testId + '"]');
    const btn = (wrap && wrap.querySelector('button')) ||
      (fallbackId ? document.getElementById(fallbackId) : null);
    if (!btn || !btn.isConnected) return false;
    if (btn.disabled || btn.getAttribute('aria-disabled') === 'true') return false;
    btn.click();
    return true;
  }

  async function sendDiadoc(settings) {
    settings = settings || getSettings();
    const nextDelayMs = parseInt(settings.diadocNextDelayMs, 10) || 2000;
    const confirmWaitMs = parseInt(settings.diadocConfirmWaitMs, 10) || 4000;
    const confirmPollMs = parseInt(settings.diadocConfirmPollMs, 10) || 250;
    if (!clickTestButton('next', 'goToNextStepButton')) {
      toast('Диадок: кнопка «Далее» не найдена или недоступна');
      return 'no-next';
    }
    log('Диадок: нажато «Далее»');
    await sleep(nextDelayMs); // автоматическое обновление страницы после «Далее»
    if (!clickTestButton('createDraftUpdDiadoc', 'sendToDiadocButton')) {
      toast('Диадок: кнопка «Отправить в Диадок» не найдена или недоступна');
      return 'no-send';
    }
    log('Диадок: нажато «Отправить в Диадок»');
    const deadline = Date.now() + confirmWaitMs;
    while (Date.now() < deadline) {
      const btn = Array.from(document.querySelectorAll('button')).find(b =>
        visible(b) && !b.disabled &&
        /^\s*Заменить\s+и\s+продолжить\s*$/i.test(b.textContent.replace(/[\s\u00a0\u2002\u202f]+/gu, ' ')));
      if (btn) {
        btn.click();
        log('Диадок: предупреждение «Заменить и продолжить» подтверждено');
        toast('Диадок: отправлено (предупреждение подтверждено)');
        return 'confirmed';
      }
      await sleep(confirmPollMs);
    }
    toast('Диадок: отправка нажата; предупреждение не появилось — проверьте вручную');
    return 'no-confirm';
  }

  // ---- Подсветка номеров заказов: жёлтым — из списка, зелёным — открытые.
  // Похожие буквы латиницы и кириллицы приравниваются (A=А, B=В и т.п.).
  const ORDER_HOMO = {A:'А',B:'В',C:'С',E:'Е',H:'Н',K:'К',M:'М',O:'О',P:'Р',T:'Т',X:'Х',Y:'У'};
  function orderNormToken(t) {
    t = String(t || '').toUpperCase().replace(/[ABCEHKMOPTXY]/g, c => ORDER_HOMO[c] || c);
    if (/^\d+$/.test(t)) t = t.replace(/^0+(?=\d)/, '');
    return t;
  }
  function orderTokensOf(text) {
    const out = new Set();
    const m = String(text || '').match(/[0-9A-Za-zА-Яа-яЁё]+/gu) || [];
    for (const raw of m) {
      const t = orderNormToken(raw);
      if (t.length >= 2) out.add(t);
    }
    return out;
  }
  let orderNumbers = new Set();
  function orderOpened() {
    if (!window.__gtinBackgroundLinks) window.__gtinBackgroundLinks = new Set();
    return window.__gtinBackgroundLinks;
  }
  function paintOrderMarks() {
    const open = orderOpened();
    if (!orderNumbers.size && !open.size) return;
    document.querySelectorAll('a[href]').forEach(a => {
      if (open.has(a.href)) {
        a.style.backgroundColor = '#90ee90';
        a.style.outline = '2px solid #228b22';
        return;
      }
      if (!orderNumbers.size) return;
      const toks = orderTokensOf(a.textContent);
      for (const t of toks) {
        if (orderNumbers.has(t)) {
          a.style.backgroundColor = '#fff59d';
          a.style.outline = '2px solid #f9a825';
          break;
        }
      }
    });
  }
  function clearYellowMarks() {
    const open = orderOpened();
    document.querySelectorAll('a[href]').forEach(a => {
      if (open.has(a.href)) return;
      if (a.style.backgroundColor === 'rgb(255, 245, 157)') {
        a.style.backgroundColor = '';
        a.style.outline = '';
      }
    });
  }
  if (!window.__gtinOrdersMarks) {
    window.__gtinOrdersMarks = {
      setNumbersFromText(text) { orderNumbers = orderTokensOf(text); paintOrderMarks(); return orderNumbers.size; },
      setNumbers(list) { orderNumbers = new Set((list || []).map(orderNormToken)); paintOrderMarks(); return orderNumbers.size; },
      clearNumbers() { orderNumbers = new Set(); clearYellowMarks(); },
      count() { return orderNumbers.size; },
      paint: paintOrderMarks,
      clearYellow: clearYellowMarks,
      tokensOf: orderTokensOf,
      normToken: orderNormToken
    };
    // Страница — SPA: документы подгружаются без перезагрузки, поэтому
    // подсветку обновляем по изменениям DOM (с дебаунсом).
    let orderScheduled = false;
    new MutationObserver(() => {
      if (orderScheduled) return;
      orderScheduled = true;
      setTimeout(() => { orderScheduled = false; paintOrderMarks(); }, 400);
    }).observe(document.documentElement, {childList: true, subtree: true});
  }

  window.gtinAndroidFill = fillAll;
  window.gtinAndroidSendDiadoc = sendDiadoc;
  log('Android page bridge loaded');
})();
