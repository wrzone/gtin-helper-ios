// Заполняет GTIN и количество кодов; сохранение не выполняется.
async function pageAction(action, expected) {
  const diagnostics = [];
  const enabled = expected?.showLog === true;
  const started = performance.now();
  let previousLogAt = started;
  function localTimestamp(date) {
    const pad = (value, length=2) => String(value).padStart(length, "0");
    const offset = -date.getTimezoneOffset();
    const sign = offset >= 0 ? "+" : "-";
    const absoluteOffset = Math.abs(offset);
    return `${date.getFullYear()}-${pad(date.getMonth()+1)}-${pad(date.getDate())} ` +
      `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}.` +
      `${pad(date.getMilliseconds(),3)} ${sign}${pad(Math.floor(absoluteOffset/60))}:${pad(absoluteOffset%60)}`;
  }
  const identities = new WeakMap(); let nextIdentity = 0;
  function snapshot(el) {
    if (!el) return null;
    if (!identities.has(el)) identities.set(el, ++nextIdentity);
    return {element:identities.get(el), value:el.value, valueAttribute:el.getAttribute("value"),
      connected:el.isConnected, disabled:el.disabled, readOnly:el.readOnly,
      selectionStart:el.selectionStart, selectionEnd:el.selectionEnd,
      focused:el.ownerDocument.activeElement===el,
      validity:el.validity?.valid, validationMessage:el.validationMessage,
      ariaInvalid:el.getAttribute("aria-invalid")};
  }
  function trace(stage, data={}) {
    if (!enabled || diagnostics.length >= 300) return;
    const now = performance.now();
    const date = new Date();
    diagnostics.push({
      ...data,
      time: localTimestamp(date),
      timestamp: date.toISOString(),
      ms: Math.round((now-started)*1000)/1000,
      deltaMs: Math.round((now-previousLogAt)*1000)/1000,
      stage
    });
    previousLogAt = now;
  }
  const eventNames=["beforeinput","input","change","blur","invalid"];
  function observe(event) {
    const el=event.target;
    if (!el?.matches?.('input[inputmode="decimal"][type="text"][placeholder="0"]')) return;
    trace("Событие поля количества", {event:event.type, trusted:event.isTrusted,
      inputType:event.inputType||null, data:event.data??null, field:snapshot(el)});
  }
  if(enabled) for(const name of eventNames) document.addEventListener(name, observe, true);
  async function execute() {
  const wait = ms => new Promise(r => setTimeout(r, ms));
  let touched = false;
  const visible = e => e.isConnected && e.getClientRects().length > 0 &&
    getComputedStyle(e).visibility !== "hidden" && getComputedStyle(e).display !== "none" &&
    !e.closest('[aria-hidden="true"],[inert]');
  const find = (root, selector) => [...root.querySelectorAll(selector)].filter(visible);
  function quantity(text) {
    const raw = String(text).trim();
    // Разрешены только цифры и разделители-пробелы, включая NBSP / narrow NBSP.
    if (!raw || !/^[0-9\s\u00a0\u202f]+$/u.test(raw)) throw Error("Количество товаров не является целым неотрицательным числом.");
    const digits = raw.replace(/[\s\u00a0\u202f]/gu, "");
    if (!/^[0-9]+$/.test(digits)) throw Error("Не удалось прочитать количество товаров.");
    return digits.replace(/^0+(?=\d)/, "");
  }
  // Количество кодов: устойчивые атрибуты из предоставленного HTML.
  // Не привязываемся к value="0": после ввода значение меняется.
  // CSS-класс и inline-style также не используются как идентификаторы.
  const codesSelector = 'input[inputmode="decimal"][type="text"][placeholder="0"]';
  // Исходное количество: span quantityGoods рядом с точной подписью.
  function goodsQuantity(scope) {
    const labels = find(scope, "label").filter(e =>
      e.textContent.replace(/[\s\u00a0\u202f]+/gu, " ").trim() === "Кол-во товаров");
    if (labels.length !== 1)
      throw Error("Не найдена однозначная подпись «Кол-во товаров» в карточке.");
    let row = labels[0].parentElement;
    while (row && scope.contains(row)) {
      const quantities = find(row, '[data-test-id="quantityGoods"]');
      const rowLabels = find(row, "label").filter(e =>
        e.textContent.replace(/[\s\u00a0\u202f]+/gu, " ").trim() === "Кол-во товаров");
      if (quantities.length) {
        if (quantities.length !== 1 || rowLabels.length !== 1)
          throw Error("Неоднозначное количество рядом с «Кол-во товаров».");
        return {value:quantity(quantities[0].textContent), raw:quantities[0].textContent};
      }
      if (row === scope) break;
      row = row.parentElement;
    }
    throw Error("Рядом с «Кол-во товаров» не найдено quantityGoods.");
  }
  const nativeSetValue = (el, text) => {
    Object.getOwnPropertyDescriptor(
      el.ownerDocument.defaultView.HTMLInputElement.prototype, "value"
    ).set.call(el, text);
  };
  // Полная эмуляция набора с клавиатуры: keydown/keypress до вставки и
  // keyup после каждого символа. Без событий клавиатуры сайт отклоняет
  // вставку и восстанавливает прежнее значение поля.
  const typeText = (el, text, attempt) => {
    el.focus();
    el.select();
    for (const ch of text) {
      const keyCode = ch.charCodeAt(0);
      const event = type => {
        const e = new KeyboardEvent(type, {key:ch, code:"Digit"+ch,
          bubbles:true, cancelable:true});
        Object.defineProperty(e, "keyCode", {get:() => keyCode});
        Object.defineProperty(e, "which", {get:() => keyCode});
        return e;
      };
      const proceed = el.dispatchEvent(event("keydown"));
      el.dispatchEvent(event("keypress"));
      if (!proceed) {
        // Сайт перехватил клавишу: вставку выполняет его обработчик.
        trace("Сайт перехватил keydown", {attempt, key:ch});
      } else {
        let inserted = false;
        if (typeof el.ownerDocument.execCommand === "function") {
          try { inserted = el.ownerDocument.execCommand("insertText", false, ch); }
          catch (e) { trace("Ошибка execCommand", {attempt, message:e.message}); }
        }
        if (!inserted) {
          const before = new InputEvent("beforeinput", {bubbles:true,
            cancelable:true, composed:true, inputType:"insertText", data:ch});
          if (el.dispatchEvent(before)) {
            const start = el.selectionStart ?? el.value.length;
            const end = el.selectionEnd ?? el.value.length;
            nativeSetValue(el, el.value.slice(0, start) + ch + el.value.slice(end));
            try { el.setSelectionRange(start + 1, start + 1); } catch {}
            el.dispatchEvent(new InputEvent("input", {bubbles:true, composed:true,
              inputType:"insertText", data:ch}));
          } else {
            // Сайт сам обрабатывает beforeinput: не дублируем вставку.
            trace("Сайт перехватил beforeinput", {attempt, key:ch});
          }
        }
      }
      el.dispatchEvent(event("keyup"));
    }
  };
  // Диагностика: какие поля карточки сейчас видны и в каком состоянии.
  const probe = () => {
    const pick = sel => {
      const all = [...document.querySelectorAll(sel)];
      const vis = all.filter(visible);
      const el = vis[0] || all[0] || null;
      return {total:all.length, visible:vis.length, field:el ? snapshot(el) : null};
    };
    return {
      names:find(document, '[data-test-id="productName"]').length,
      gtin:pick('input[inputmode="numeric"][type="text"]'),
      goods:pick('[data-test-id="quantityGoods"]'),
      codes:pick(codesSelector),
      codesHtml:(document.querySelector('[data-test-id="codesCount"]')?.outerHTML || "").slice(0, 300)
    };
  };
  async function replaceCodes(value) {
    // Вводим только исходное количество целиком: без добавления нуля.
    const target = quantity(value);
    // Свежая проверка полей. Возвращает null, если поля временно недоступны:
    // сайт перерисовывает карточку после ввода, и поле количества на время
    // исчезает из DOM — это повод подождать и повторить, а не ошибка.
    // Реальное изменение карточки или GTIN — по-прежнему фатально.
    const freshState = (attempt, phase) => {
      let state;
      try { state = read(); }
      catch (e) { trace(phase, {attempt, message:e.message, probe:probe()}); return null; }
      check(state);
      if (state.g.value !== expected.gtin)
        throw Error("GTIN изменился перед вводом количества. Сохранение запрещено.");
      return state;
    };
    // Пять попыток: перерисовка карточки после ввода может длиться больше
    // секунды. Если при повторном входе значение уже на месте, ввод не
    // повторяется.
    for (let attempt = 1; attempt <= 5; attempt++) {
      let state = freshState(attempt, "Поля карточки временно недоступны");
      if (!state) { await wait(400); continue; }
      if (sameQuantity(state.c.value, target)) {
        trace("Значение уже в поле", {attempt, field:snapshot(state.c)});
      } else {
        trace("Начало ввода", {attempt, target, field:snapshot(state.c)});
        typeText(state.c, target, attempt);
        trace("После эмуляции набора", {attempt, target, field:snapshot(state.c)});
      }
      await wait(150);
      state = freshState(attempt, "Поля после ввода недоступны");
      if (!state) { await wait(400); continue; }
      trace("Проверка после ввода", {attempt, field:snapshot(state.c)});
      if (!sameQuantity(state.c.value, target)) {
        trace("Сайт не принял значение: повторный ввод", {attempt, expected:target, actual:state.c.value});
        await wait(400);
        continue;
      }
      trace("Перед change и blur", {attempt, field:snapshot(state.c)});
      state.c.dispatchEvent(new Event("change", {bubbles:true}));
      state.c.blur();
      // Постоянное ожидание, без увеличения от попытки к попытке.
      await wait(1000);
      state = freshState(attempt, "Поля после ожидания недоступны");
      if (!state) { await wait(400); continue; }
      trace("Через 1 секунду после ввода", {attempt, field:snapshot(state.c), expected:value});
      if (sameQuantity(state.c.value, target)) return;
      trace("Сайт откатил значение: повторный ввод", {attempt, expected:target, actual:state.c.value});
      await wait(400);
    }
    // Итоговое значение проверяет вызывающий код: он решает, сохранять ли
    // карточку с предупреждением.
  }

  function read() {
    const names = find(document, '[data-test-id="productName"]');
    if (names.length !== 1) throw Error("Нужна одна видимая карточка с названием товара.");
    let scope = names[0].parentElement;
    while (scope) {
      const gs = find(scope, 'input[inputmode="numeric"][type="text"]');
      const qs = find(scope, '[data-test-id="quantityGoods"]');
      const cs = find(scope, codesSelector);
      if (gs.length && qs.length && cs.length) {
        if (gs.length !== 1 || qs.length !== 1 || cs.length !== 1)
          throw Error("Найдено несколько подходящих полей. Оставьте одну карточку.");
        if ([gs[0], cs[0]].some(e => e.disabled || e.readOnly))
          throw Error("Поле GTIN или количества кодов недоступно.");
        const source = goodsQuantity(scope);
        return {name:names[0].textContent.trim(), g:gs[0], c:cs[0],
          quantity:source.value, quantityRaw:source.raw};
      }
      scope = scope.parentElement;
    }
    throw Error("Не найдены GTIN, количество товаров или поле количества кодов.");
  }
  // Проверка GTIN не зависит от наличия подписи или поля количества.
  function readIdentity() {
    const ns = find(document, '[data-test-id="productName"]');
    if (ns.length !== 1) throw Error("Не удалось подтвердить одну открытую карточку.");
    if (expected?.name && ns[0].textContent.trim() !== expected.name)
      throw Error("Открыта другая карточка. Сохранение запрещено.");
    let root = ns[0].parentElement, identity=null;
    while (root) {
      const inputs = find(root, 'input[inputmode="numeric"][type="text"]');
      if (inputs.length) {
        if (inputs.length !== 1) {
          if(identity)return identity;
          throw Error("Неоднозначное поле GTIN.");
        }
        const codes = find(root, codesSelector);
        identity={name:ns[0].textContent.trim(), g:inputs[0],
          c:codes.length===1?codes[0]:null};
        if(identity.c)return identity;
      }
      if(root.matches?.('[role="dialog"],dialog,[aria-modal="true"]'))break;
      root = root.parentElement;
    }
    if(identity)return identity;
    throw Error("Не удалось найти GTIN для проверки перед сохранением.");
  }
  async function confirmedIdentity() {
    let lastError;
    for (let n=0;n<10;n++) {
      try {
        const identity=readIdentity();
        if(identity.g.value!==expected.gtin)
          throw Error("GTIN не совпадает с нужным. Сохранение запрещено.");
        return identity;
      } catch(e) { lastError=e; }
      await wait(200);
    }
    throw lastError;
  }
  function replace(input, value, editing = false) {
    input.focus();
    input.select();
    // Вторая попытка: нативная замена выделенного текста, если браузер её поддерживает.
    // execCommand устарел; при недоступности используем setter + input.
    let edited = false;
    if (editing && typeof document.execCommand === "function") {
      try { edited = document.execCommand("insertText", false, value); } catch {}
    }
    if (!edited) {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, value);
      input.dispatchEvent(new InputEvent("input", {
        bubbles:true, composed:true, inputType:"insertText", data:value
      }));
    }
    input.dispatchEvent(new Event("change", {bubbles:true}));
    input.blur();
  }
  function sameQuantity(value, expectedValue) {
    try { return quantity(value) === quantity(expectedValue); } catch { return false; }
  }
  function check(s) {
    if (s.name !== expected.name || (expected.insertQuantity !== false && s.quantity !== expected.quantity))
      throw Error("Название или количество товаров изменились. Нажмите кнопку ещё раз.");
  }
  // Общий лимит на карточку: три ввода, проверка спустя 1 / 2 / 3 секунды.
  let gtinAttempts = 0;
  async function ensureGtin() {
    let current = read();
    check(current);
    while (current.g.value !== expected.gtin) {
      if (String(current.g.value).trim() !== "" && gtinAttempts > 0)
        throw Error(`Сайт изменил GTIN. В поле: ${JSON.stringify(current.g.value)}. Проверьте вручную.`);
      if (gtinAttempts >= 3)
        throw Error("Поле GTIN осталось пустым после 3 попыток (ожидание 1, 2 и 3 секунды).");
      // Только первый ввод заменяет исходное значение; повторы — лишь для пустого поля.
      gtinAttempts++;
      replace(current.g, expected.gtin, gtinAttempts > 1);
      await wait(gtinAttempts * 1000);
      current = read();
      check(current);
    }
    return current;
  }
  try {
    if (action === "verify") {
      const identity = await confirmedIdentity();
      return {ok:true, name:identity.name, gtin:identity.g.value,
        oldGtin:identity.g.value, oldCodes:identity.c?.value ?? null};
    }
    if (action === "forceOne") {
      await confirmedIdentity();
      return await fallbackQuantity("Кнопка сохранения недоступна или карточка не закрылась после сохранения.");
    }
    let s = read();
    trace("Источник количества в открытой карточке", {selector:'[data-test-id="quantityGoods"]', label:"Кол-во товаров", raw:s.quantityRaw, normalized:s.quantity, field:snapshot(s.c)});
    if (action === "preview") return {name:s.name, oldGtin:s.g.value, oldCodes:s.c.value, quantityRaw:s.quantityRaw, codes:sameQuantity(s.c.value,s.quantity)?s.quantity:null, quantity:s.quantity};
    if (action !== "fill" || !expected || !/^(?:\d{8}|\d{12}|\d{13}|\d{14})$/.test(expected.gtin))
      throw Error("Некорректный GTIN.");
    // Целевое количество кодов: с множителем из таблицы, если он передан.
    // expected.quantity остаётся исходным «Кол-во товаров» для проверок карточки.
    const targetCodes = expected.codesQuantity || expected.quantity;
    check(s);
    if (s.g.value !== expected.oldGtin || (expected.insertQuantity !== false && s.c.value !== expected.oldCodes))
      throw Error("Поля изменились. Нажмите кнопку ещё раз.");
    touched = true;
    s = await ensureGtin();
    if (expected.insertQuantity === false) {
      s = read();
      check(s);
      if (s.g.value !== expected.gtin) throw Error("GTIN не подтверждён.");
      return {ok:true, gtin:s.g.value, quantitySkipped:true,
        actualQuantity:s.c.value, quantityConfirmed:null};
    }
    // При обработке страницы сначала пробуем сохранить после одного вызова
    // ввода (внутри — до трёх попыток). Ошибка количества не отменяет
    // отдельную проверку карточки и GTIN.
    if (expected.saveAfterFirstQuantityAttempt === true) {
      let inputError = null;
      trace("Ввод количества перед сохранением",
        {expected:targetCodes});
      try {
        s = read();
        check(s);
        if (s.g.value !== expected.gtin)
          throw Error("GTIN изменился перед вводом количества.");
        await replaceCodes(targetCodes);
      } catch (e) {
        inputError = e.message || String(e);
        trace("Ошибка первой попытки количества", {message:inputError});
      }
      const identity = await confirmedIdentity();
      const actual = identity.c?.value ?? null;
      const confirmed = sameQuantity(actual, targetCodes);
      trace("Передача управления сохранению после первой попытки",
        {expected:targetCodes,actual,confirmed,inputError});
      return {ok:true,gtin:identity.g.value,quantity:targetCodes,
        actualQuantity:actual,quantityConfirmed:confirmed,
        warning:confirmed ? null :
          `После первой попытки: нужно ${targetCodes}, в поле ${JSON.stringify(actual)}.` +
          (inputError ? ` Ошибка ввода: ${inputError}.` : "") +
          " Выполняется попытка сохранения; проверьте количество вручную."};
    }
    // После GTIN сайт может перерисовать поле — используем свежий элемент.
    const attempts = [];
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
      s = read();
      check(s);
      if (s.g.value !== expected.gtin) s = await ensureGtin();
      // Получаем поле заново перед КАЖДЫМ вводом, в том числе после
      // ожидания/повторного ввода GTIN: сайт мог заменить input в DOM.
      s = read();
      check(s);
      if (s.g.value !== expected.gtin)
        throw Error("GTIN изменился перед вводом количества. Сохранение запрещено.");
      trace("Начало попытки количества", {attempt:attempt+1, expected:targetCodes, field:snapshot(s.c)});
      await replaceCodes(targetCodes);
      let stable = true;
      for (const delay of [250, 450, 650]) {
        await wait(delay);
        s = read();
        check(s);
        if (s.g.value !== expected.gtin) s = await ensureGtin();
        trace("Проверка устойчивости значения", {attempt:attempt+1, afterDelay:delay, expected:targetCodes, field:snapshot(s.c), matches:sameQuantity(s.c.value, targetCodes)});
        if (!sameQuantity(s.c.value, targetCodes)) {
          trace("Значение не совпало: сайт изменил число или ввод не принят", {expected:targetCodes, actual:s.c.value, note:"Точная внутренняя причина сайта недоступна; сравните события и снимки поля выше."});
          stable = false;
          attempts.push(`попытка ${attempt+1}: источник ${JSON.stringify(s.quantityRaw)}, нужно ${targetCodes}, в поле ${JSON.stringify(s.c.value)}`);
          break;
        }
      }
      if (stable) return {ok:true, gtin:s.g.value, quantity:targetCodes,
        actualQuantity:s.c.value, quantityRaw:s.quantityRaw, quantityConfirmed:true};
      } catch (e) {
        trace("Ошибка попытки количества; проверяем GTIN отдельно", {
          attempt:attempt+1, expected:targetCodes, message:e.message
        });
        const identity=await confirmedIdentity();
        attempts.push(`попытка ${attempt+1}: ${e.message}; в поле ${JSON.stringify(identity.c?.value ?? null)}`);
        // Даже исчезновение поля количества не отменяет сохранение с верным GTIN.
        // Между неудачными попытками одинаковое ожидание.
        await wait(1000);
      }
    }
    // Без ручного ввода: резервное количество 1; GTIN проверяется всегда.
    async function fallbackQuantity(reason) {
      const required=BigInt(quantity(targetCodes));

      const target="1";
      trace("Переход к резервному количеству",{reason,expected:targetCodes,target});
      for(let attempt=1;attempt<=3;attempt++){
        const identity=await confirmedIdentity();
        const candidates=find(document,codesSelector);
        const input=identity.c || (candidates.length===1?candidates[0]:null);
        if(!input || input.disabled || input.readOnly){
          trace("Резервное поле недоступно",{attempt});
          await wait(1000);continue;
        }
        typeText(input,target,attempt);
        input.dispatchEvent(new Event("change",{bubbles:true}));
        input.blur();
        await wait(1000);
        let actual=null,stable=true;
        for(const delay of [0,250,450]){
          await wait(delay);
          const current=await confirmedIdentity();
          const fields=find(document,codesSelector);
          const field=current.c || (fields.length===1?fields[0]:null);
          actual=field?.value ?? null;
          trace("Проверка резервного количества",{attempt,expected:targetCodes,target,actual});
          try{
            const n=BigInt(quantity(actual));
            if(n !== 1n)stable=false;
          }catch{stable=false;}
          if(!stable)break;
        }
        if(stable){
          const verified=await confirmedIdentity();
          return {ok:true,gtin:verified.g.value,quantity:targetCodes,
            actualQuantity:actual,quantityConfirmed:required===1n,
            fallbackQuantity:true,
            warning:`Резервное количество: требовалось ${targetCodes}, установлено ${actual}. Причина: ${reason}. Проверьте и исправьте вручную.`};
        }
      }
      throw Error("Сайт не принял даже резервное положительное количество. Сохранение не выполнялось.");
    }
    return await fallbackQuantity(
      "Количество не подтвердилось после трёх попыток. " + attempts.join("; "));

  } catch (e) {
    return {error:(e.message || String(e)) + (touched ?
      "\nПоля могли измениться. Проверьте оба; сохранение не выполнялось." : "")};
  }
  }
  try {
    const result = await execute();
    trace(result.error ? "Ошибка" : "Результат", {error:result.error||null,
      expected:expected?.quantity, actual:result.actualQuantity,
      confirmed:result.quantityConfirmed, warning:result.warning||null});
    return {...result, ...(enabled ? {log:diagnostics} : {})};
  } catch(e) {
    trace("Необработанная ошибка", {message:e.message});
    return {error:e.message||String(e), ...(enabled ? {log:diagnostics} : {})};
  } finally {
    if(enabled) for(const name of eventNames) document.removeEventListener(name, observe, true);
  }
}

