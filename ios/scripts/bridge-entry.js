import ePub from '../../packages/epubjs/src/index.js'

const COLOR_MAP = {
  yellow: 'rgba(217, 119, 6, 0.24)',
  red: 'rgba(220, 38, 38, 0.24)',
  green: 'rgba(22, 163, 74, 0.24)',
  blue: 'rgba(37, 99, 235, 0.24)',
}

const DEFAULT_STYLE = {
  html: {
    padding: '0 !important',
  },
  body: {
    background: 'transparent',
  },
  'a:any-link': {
    color: '#3b82f6 !important',
    'text-decoration': 'none !important',
  },
  '::selection': {
    'background-color': 'rgba(3, 102, 214, 0.22)',
  },
}

function post(type, payload = {}) {
  try {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.flow) {
      window.webkit.messageHandlers.flow.postMessage({ type, ...payload })
    } else if (window.__flowTestLog) {
      window.__flowTestLog.push({ type, ...payload })
    }
  } catch (err) {
    console.error('post failed', err)
  }
}

function compareHref(sectionHref, navitemHref) {
  if (!sectionHref || !navitemHref) return false
  const [target] = navitemHref.split('#')
  return sectionHref.endsWith(target) || (target && target.endsWith(sectionHref))
}

function flattenToc(items, depth = 0) {
  if (!Array.isArray(items)) return []
  return items.map((item) => ({
    id: item.id || item.href || String(Math.random()),
    href: item.href || '',
    label: (item.label || '').trim(),
    depth,
    subitems: flattenToc(item.subitems || [], depth + 1),
  }))
}

function findNavItem(items, sectionHref) {
  if (!Array.isArray(items)) return null
  for (const item of items) {
    if (compareHref(sectionHref, item.href)) return item
    if (item.subitems && item.subitems.length) {
      const child = findNavItem(item.subitems, sectionHref)
      if (child) return child
    }
  }
  return null
}

function camelToSnake(str) {
  return str.replace(/[A-Z]/g, (ch) => `-${ch.toLowerCase()}`)
}

let currentBook = null
let currentRendition = null
let currentSections = []
let currentNav = null
let currentSection = null
let currentView = null
let currentAnnotations = []
let renderedAnnotationCfis = new Set()
let currentTypography = {}
let currentTheme = { dark: false, bg: '#ffffff', fg: '#14171a' }
let currentCustomFonts = []
let enableSelectionMenu = true

function totalLength() {
  return currentSections.reduce((acc, s) => acc + (s.length || 0), 0)
}

function buildTypographyCss(typo, theme, customFonts) {
  const fontFaceCss = (customFonts || [])
    .map((f) => {
      const safeName = String(f.family || '').replace(/"/g, '')
      return `@font-face { font-family: "${safeName}"; src: url("${f.url}"); font-display: swap; }`
    })
    .join('\n')

  const rules = []
  if (theme && theme.fg) rules.push(`color: ${theme.fg} !important;`)
  if (typo) {
    for (const key of ['fontSize', 'fontWeight', 'fontFamily', 'lineHeight', 'textAlign']) {
      const val = typo[key]
      if (val !== undefined && val !== null && val !== '') {
        rules.push(`${camelToSnake(key)}: ${val} !important;`)
      }
    }
  }

  let css = `${fontFaceCss}\nhtml, body { background: ${(theme && theme.bg) || 'transparent'} !important; -webkit-text-size-adjust: 100% !important; text-size-adjust: 100% !important; }\n`
  css += `a, article, cite, div, li, p, pre, span, table, body { ${rules.join(' ')} }\n`
  css += `a:any-link { color: ${theme && theme.dark ? '#5aa9ff' : '#005eb8'} !important; text-decoration: none !important; }\n`
  css += `img { max-width: 100% !important; height: auto !important; }\n`
  return css
}

function applyStylesToView() {
  if (!currentRendition) return
  try {
    const contentsList = currentRendition.getContents()
    const css = buildTypographyCss(currentTypography, currentTheme, currentCustomFonts)
    for (const contents of contentsList) {
      contents.addStylesheetCss(css, 'flow-custom')
      if (currentTypography && currentTypography.zoom && currentTypography.zoom !== 1) {
        const z = Number(currentTypography.zoom)
        const body = contents.content
        if (body && z > 0) {
          body.style.transformOrigin = 'top left'
          body.style.transform = `scale(${z})`
        }
      }
    }
  } catch (err) {
    console.error('applyStylesToView', err)
  }
}

function syncRenderedAnnotations() {
  if (!currentRendition) return
  for (const cfi of renderedAnnotationCfis) {
    try {
      currentRendition.annotations.remove(cfi, 'highlight')
    } catch {}
  }
  renderedAnnotationCfis.clear()

  for (const ann of currentAnnotations) {
    try {
      const fill = COLOR_MAP[ann.color] || COLOR_MAP.yellow
      currentRendition.annotations.highlight(
        ann.cfi,
        ann,
        (e) => {
          const rect = e && e.target ? e.target.getBoundingClientRect() : { left: 0, top: 0, width: 0, height: 0 }
          post('annotationTap', {
            annotation: ann,
            rect: { x: rect.left, y: rect.top, width: rect.width, height: rect.height },
          })
        },
        'flow-hl',
        { fill, 'fill-opacity': '1', 'mix-blend-mode': 'multiply' }
      )
      renderedAnnotationCfis.add(ann.cfi)
    } catch {}
  }
}

function attachIframeInteractions(view) {
  const doc = view.document
  const win = view.window
  if (!doc || !win) return

  let touchStartX = 0
  let touchStartY = 0
  let touchStartTime = 0

  doc.addEventListener('touchstart', (e) => {
    if (e.touches.length !== 1) return
    touchStartX = e.touches[0].clientX
    touchStartY = e.touches[0].clientY
    touchStartTime = Date.now()
  }, { passive: true })

  doc.addEventListener('touchend', (e) => {
    if (!e.changedTouches.length) return
    const dx = e.changedTouches[0].clientX - touchStartX
    const dy = e.changedTouches[0].clientY - touchStartY
    const dt = Date.now() - touchStartTime

    const sel = win.getSelection()
    if (sel && sel.toString().trim().length > 0) return

    if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(dy) * 1.4 && dt < 600) {
      if (dx < 0) window.FlowBridge.next()
      else window.FlowBridge.prev()
      return
    }

    if (Math.abs(dx) < 12 && Math.abs(dy) < 12 && dt < 350) {
      const target = e.target
      if (target && target.closest && target.closest('a')) return
      if (target && target.tagName === 'IMG') {
        post('imageTap', { src: target.src, alt: target.alt || '' })
        return
      }
      const vw = window.innerWidth || 375
      const iframeRect = view.iframe ? view.iframe.getBoundingClientRect() : { left: 0 }
      const screenX = (e.changedTouches[0].clientX + iframeRect.left) % vw
      const normX = screenX < 0 ? screenX + vw : screenX
      const ratio = normX / vw
      if (ratio < 0.28) post('tap', { zone: 'left' })
      else if (ratio > 0.72) post('tap', { zone: 'right' })
      else post('tap', { zone: 'center' })
    }
  }, { passive: true })

  doc.addEventListener('click', (e) => {
    const target = e.target
    if (target && target.tagName === 'IMG') {
      post('imageTap', { src: target.src, alt: target.alt || '' })
    }
  })

  let selTimer = null
  doc.addEventListener('selectionchange', () => {
    if (!enableSelectionMenu) return
    clearTimeout(selTimer)
    selTimer = setTimeout(() => {
      try {
        const sel = win.getSelection()
        if (!sel || sel.isCollapsed) return
        const text = sel.toString().trim()
        if (!text) return
        const range = sel.getRangeAt(0)
        const cfi = view.contents.cfiFromRange(range)
        const r = range.getBoundingClientRect()
        const iframeRect = view.iframe ? view.iframe.getBoundingClientRect() : { left: 0, top: 0 }
        post('selection', {
          text,
          cfi,
          spineIndex: currentSection ? currentSection.index : 0,
          spineTitle: (currentSection && currentSection.navitem && currentSection.navitem.label) || '',
          rect: {
            x: r.left + iframeRect.left,
            y: r.top + iframeRect.top,
            width: r.width,
            height: r.height,
          },
        })
      } catch {}
    }, 180)
  })
}

async function blobToBase64(blob) {
  return new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onloadend = () => {
      const s = String(r.result || '')
      const comma = s.indexOf(',')
      resolve(comma >= 0 ? s.slice(comma + 1) : s)
    }
    r.onerror = reject
    r.readAsDataURL(blob)
  })
}

window.FlowBridge = {
  async loadBook(opts) {
    try {
      if (currentRendition) {
        try { currentRendition.destroy() } catch {}
      }
      if (currentBook) {
        try { currentBook.destroy() } catch {}
      }

      const viewer = document.getElementById('viewer')
      viewer.innerHTML = ''

      currentTypography = opts.typography || {}
      currentTheme = opts.theme || { dark: false, bg: '#ffffff', fg: '#14171a' }
      currentCustomFonts = opts.customFonts || []
      currentAnnotations = opts.annotations || []
      enableSelectionMenu = opts.enableSelectionMenu !== false

      document.documentElement.style.background = currentTheme.bg || '#ffffff'
      document.body.style.background = currentTheme.bg || '#ffffff'

      const res = await fetch(opts.url)
      if (!res.ok) throw new Error(`Failed to fetch EPUB (${res.status})`)
      const buf = await res.arrayBuffer()

      currentBook = ePub(buf)
      const [metadata, nav, spine] = await Promise.all([
        currentBook.loaded.metadata,
        currentBook.loaded.navigation,
        currentBook.loaded.spine,
      ])
      currentNav = nav

      const spread = (currentTypography && currentTypography.spread) || 'none'
      currentRendition = currentBook.renderTo(viewer, {
        width: '100%',
        height: '100%',
        spread,
        allowScriptedContent: true,
      })

      currentRendition.themes.default(DEFAULT_STYLE)

      currentRendition.on('rendered', (section, view) => {
        currentSection = section
        currentSection.navitem = findNavItem(currentNav && currentNav.toc, section.href)
        currentView = view
        applyStylesToView()
        syncRenderedAnnotations()
        attachIframeInteractions(view)
      })

      currentRendition.on('relocated', (loc) => {
        const start = loc.start
        let percentage = 0
        const tot = totalLength()
        if (currentSections.length && tot > 0) {
          const i = currentSections.findIndex((s) => s.href === start.href)
          if (i >= 0) {
            const prevLen = currentSections.slice(0, i).reduce((acc, s) => acc + (s.length || 0), 0)
            const curLen = currentSections[i].length || 0
            const disp = start.displayed && start.displayed.total ? start.displayed.page / start.displayed.total : 0
            percentage = (prevLen / tot) + (curLen / tot) * disp
          }
        }
        const navItem = findNavItem(currentNav && currentNav.toc, start.href)
        post('relocated', {
          cfi: start.cfi,
          percentage: Math.max(0, Math.min(1, percentage)),
          chapterTitle: navItem ? navItem.label.trim() : '',
          spineIndex: start.index || 0,
          atStart: Boolean(loc.atStart),
          atEnd: Boolean(loc.atEnd),
          href: start.href || '',
        })
      })

      await currentRendition.display(opts.cfi || undefined)

      // Load spine sections in background for accurate percentage, search, and image gallery
      const sections = spine.spineItems || []
      Promise.all(sections.map((s) => s.load(currentBook.load.bind(currentBook)).catch(() => null))).then(() => {
        const images = []
        sections.forEach((s) => {
          s.length = (s.document && s.document.body && s.document.body.textContent)
            ? s.document.body.textContent.length
            : 0
          s.navitem = findNavItem(currentNav && currentNav.toc, s.href)
          if (s.document) {
            const imgs = [...s.document.querySelectorAll('img')]
            s.images = imgs.map((el) => el.getAttribute('src') || '')
            for (const el of imgs) {
              const rawSrc = el.getAttribute('src')
              if (!rawSrc) continue
              const resolved = s.resolve ? s.resolve(rawSrc) : rawSrc
              images.push({ path: resolved, alt: el.alt || '', chapter: (s.navitem && s.navitem.label.trim()) || '' })
            }
          }
        })
        currentSections = sections
        const tot = totalLength()
        let cum = 0
        const sectionPercents = {}
        for (const s of sections) {
          sectionPercents[s.href] = tot > 0 ? cum / tot : 0
          cum += s.length || 0
        }
        post('sectionsLoaded', { images, sectionPercents })
        // Re-emit exact percentage for the currently displayed location now that section lengths are known
        try {
          const loc = currentRendition && currentRendition.currentLocation()
          if (loc && loc.start) {
            const start = loc.start
            const i = currentSections.findIndex((s) => s.href === start.href)
            if (i >= 0 && tot > 0) {
              const prevLen = currentSections.slice(0, i).reduce((acc, s) => acc + (s.length || 0), 0)
              const curLen = currentSections[i].length || 0
              const disp = start.displayed && start.displayed.total ? start.displayed.page / start.displayed.total : 0
              const pct = Math.max(0, Math.min(1, (prevLen / tot) + (curLen / tot) * disp))
              const navItem = findNavItem(currentNav && currentNav.toc, start.href)
              post('relocated', {
                cfi: start.cfi,
                percentage: pct,
                chapterTitle: navItem ? navItem.label.trim() : '',
                spineIndex: start.index || 0,
                atStart: Boolean(loc.atStart),
                atEnd: Boolean(loc.atEnd),
                href: start.href || '',
              })
            }
          }
        } catch {}
      })

      post('ready', {
        metadata,
        toc: flattenToc(nav && nav.toc),
      })
    } catch (err) {
      post('error', { message: String(err && err.message ? err.message : err) })
    }
  },

  next() {
    if (currentRendition) currentRendition.next()
  },

  prev() {
    if (currentRendition) currentRendition.prev()
  },

  display(target) {
    if (currentRendition) currentRendition.display(target)
  },

  displayFromSelector(href, selector) {
    if (!currentRendition) return
    const section = currentSections.find((s) => compareHref(s.href, href))
    if (section && section.document && selector) {
      try {
        const el = section.document.querySelector(selector)
        if (el) {
          currentRendition.display(section.cfiFromElement(el))
          return
        }
      } catch {}
    }
    currentRendition.display(href)
  },

  applyTypography(typo, theme, customFonts) {
    const prevSpread = currentTypography && currentTypography.spread
    currentTypography = typo || {}
    if (theme) {
      currentTheme = theme
      document.documentElement.style.background = theme.bg || '#ffffff'
      document.body.style.background = theme.bg || '#ffffff'
    }
    if (customFonts) currentCustomFonts = customFonts
    if (currentRendition && currentTypography.spread && currentTypography.spread !== prevSpread) {
      try { currentRendition.spread(currentTypography.spread) } catch {}
    }
    applyStylesToView()
  },

  setSelectionMenuEnabled(enabled) {
    enableSelectionMenu = Boolean(enabled)
  },

  setAnnotations(annotations) {
    currentAnnotations = annotations || []
    syncRenderedAnnotations()
  },

  clearSelection() {
    try {
      if (currentView && currentView.window) {
        currentView.window.getSelection().removeAllRanges()
      }
    } catch {}
  },

  resize() {
    try {
      if (currentRendition) currentRendition.resize()
    } catch {}
  },

  async search(query) {
    const q = String(query || '').trim()
    if (!q || !currentSections.length) {
      post('searchResults', { query: q, groups: [] })
      return
    }
    const groups = []
    for (const s of currentSections) {
      try {
        const found = s.find(q)
        if (found && found.length) {
          groups.push({
            title: (s.navitem && s.navitem.label.trim()) || s.href,
            spineIndex: s.index,
            matches: found.map((m) => ({ cfi: m.cfi, excerpt: m.excerpt })),
          })
        }
      } catch {}
    }
    post('searchResults', { query: q, groups })
  },

  async extractMetadata(url, requestId) {
    try {
      const res = await fetch(url)
      const buf = await res.arrayBuffer()
      const book = ePub(buf)
      const metadata = await book.loaded.metadata
      let coverBase64 = null
      let coverMime = 'image/jpeg'
      try {
        const coverUrl = await book.coverUrl()
        if (coverUrl) {
          const cRes = await fetch(coverUrl)
          const blob = await cRes.blob()
          coverMime = blob.type || 'image/jpeg'
          coverBase64 = await blobToBase64(blob)
        }
      } catch {}
      try { book.destroy() } catch {}
      post('metadataExtracted', { requestId, metadata, coverBase64, coverMime })
    } catch (err) {
      post('metadataExtracted', { requestId, error: String(err && err.message ? err.message : err) })
    }
  },
}

window.FlowBridge.getArchiveImage = async function (archivePath, requestId) {
  try {
    if (!currentBook || !currentBook.archive) throw new Error('No book loaded')
    const blob = await currentBook.archive.getBlob(archivePath)
    if (!blob) throw new Error('Image not found')
    const base64 = await blobToBase64(blob)
    post('archiveImage', { requestId, path: archivePath, base64, mime: blob.type || 'image/png' })
  } catch (err) {
    post('archiveImage', { requestId, path: archivePath, error: String(err && err.message ? err.message : err) })
  }
}
