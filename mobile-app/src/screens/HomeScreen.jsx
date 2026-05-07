import { useMemo, useState } from 'react'
import {
  ScrollView,
  View,
  Text,
  TouchableOpacity,
  StyleSheet,
  ActivityIndicator,
  Platform,
  Alert,
  TextInput,
  StatusBar,
} from 'react-native'
import { SafeAreaView } from 'react-native'
import {
  downloadAsync,
  cacheDirectory,
  documentDirectory,
  makeDirectoryAsync,
  StorageAccessFramework,
  readAsStringAsync,
  writeAsStringAsync,
  EncodingType,
} from 'expo-file-system/legacy'
import StatusCard from '../components/StatusCard'
import { getFormats, getDownloadUrl } from '../services/api'

const formatBytes = (bytes) => {
  const value = Number(bytes)
  if (!value || Number.isNaN(value) || value <= 0) return 'Unknown'
  const units = ['B', 'KB', 'MB', 'GB']
  let size = value
  let idx = 0
  while (size >= 1024 && idx < units.length - 1) {
    size /= 1024
    idx += 1
  }
  return `${size.toFixed(idx === 0 ? 0 : 2)} ${units[idx]}`
}

const labelForFormat = (format) => {
  const type = format.type || (format.ext === 'mp3' ? 'Audio' : 'Video')
  const quality = format.quality || format.resolution || 'Unknown'
  const ext = format.ext || 'unknown'
  return `${type} - ${quality} (${ext})`
}

export default function HomeScreen() {
  const fixedDownloadDir = `${documentDirectory || ''}downloads/`
  const [url, setUrl] = useState('')
  const [title, setTitle] = useState('')
  const [formats, setFormats] = useState([])
  const [selectedType, setSelectedType] = useState('mp4')
  const [selectedFormatId, setSelectedFormatId] = useState('')
  const [status, setStatus] = useState('idle')
  const [message, setMessage] = useState('Paste a URL and fetch formats.')
  const [progressText, setProgressText] = useState('0%')
  const [busy, setBusy] = useState(false)
  const [selectedFolderUri, setSelectedFolderUri] = useState('')

  const availableFormats = useMemo(() => {
    const typeFiltered = formats.filter((f) => {
      if (!f?.format_id || !f?.ext) return false
      if (selectedType === 'mp3') return f.ext === 'mp3'
      return f.ext === 'mp4'
    })
    return typeFiltered
  }, [formats, selectedType])

  const selectedFormat = availableFormats.find((f) => f.format_id === selectedFormatId)

  const selectType = (type) => {
    setSelectedType(type)
    const next = formats.find((f) => {
      if (!f?.format_id || !f?.ext) return false
      if (type === 'mp3') return f.ext === 'mp3'
      return f.ext === 'mp4'
    })
    setSelectedFormatId(next?.format_id || '')
  }

  const handleFetchFormats = async () => {
    if (!url.trim()) return
    try {
      setBusy(true)
      setStatus('fetching')
      setMessage('Fetching formats...')
      setProgressText('20%')

      const data = await getFormats(url.trim())
      const received = data?.formats || []
      setFormats(received)
      setTitle(data?.title || '')

      const next = received.find((f) => {
        if (!f?.format_id || !f?.ext) return false
        if (selectedType === 'mp3') return f.ext === 'mp3'
        return f.ext === 'mp4'
      })
      setSelectedFormatId(next?.format_id || '')
      setStatus('ready')
      setMessage('Formats loaded. Select one and download.')
      setProgressText('100%')
    } catch (error) {
      let errMsg = 'Failed to fetch formats.'
      if (error.response) {
        errMsg = error.response.data?.error || error.response.data?.message || `Server error (${error.response.status})`
      } else if (error.request) {
        errMsg = 'Network error: Cannot reach the server. Make sure backend is running on http://10.0.2.2:5000'
      } else {
        errMsg = error.message || 'Unknown error occurred'
      }
      console.error('[handleFetchFormats] Error:', errMsg, error)
      setStatus('error')
      setMessage(errMsg)
      setProgressText('0%')
    } finally {
      setBusy(false)
    }
  }

  const handleDownload = async () => {
    if (!selectedFormat || !url.trim()) return

    try {
      setBusy(true)
      setStatus('downloading')
      setMessage('Downloading file...')
      setProgressText('0%')

      const downloadUrl = getDownloadUrl({
        url: url.trim(),
        formatId: selectedFormat.format_id,
        ext: selectedFormat.ext,
        title,
      })

      const extension = selectedType === 'mp3' ? 'mp3' : (selectedFormat.ext || 'mp4')
      const safeTitle = (title || 'download').replace(/[\\/:*?"<>|]/g, '_')
      let savedPath = `${fixedDownloadDir}${safeTitle}.${extension}`

      if (Platform.OS === 'android' && selectedFolderUri) {
        const tmpUri = `${cacheDirectory}${safeTitle}.${extension}`
        await downloadAsync(downloadUrl, tmpUri)
        const safFileUri = await StorageAccessFramework.createFileAsync(
          selectedFolderUri,
          `${safeTitle}.${extension}`,
          'application/octet-stream'
        )
        const base64 = await readAsStringAsync(tmpUri, { encoding: EncodingType.Base64 })
        await writeAsStringAsync(safFileUri, base64, { encoding: EncodingType.Base64 })
        savedPath = safFileUri
      } else {
        await makeDirectoryAsync(fixedDownloadDir, { intermediates: true })
        await downloadAsync(downloadUrl, savedPath)
      }

      setProgressText('100%')
      setStatus('success')
      setMessage(`Downloaded to ${savedPath}`)
    } catch (error) {
      let errMsg = 'Download failed.'
      if (error.response) {
        errMsg = error.response.data?.error || error.response.data?.message || `Server error (${error.response.status})`
      } else if (error.request) {
        errMsg = 'Network error: Cannot reach the server'
      } else {
        errMsg = error.message || 'Unknown error occurred'
      }
      console.error('[handleDownload] Error:', errMsg, error)
      setStatus('error')
      setMessage(errMsg)
      setProgressText('0%')
    } finally {
      setBusy(false)
    }
  }

  const handlePickFolder = async () => {
    if (Platform.OS !== 'android') {
      Alert.alert('Folder Selection', 'Folder picker is supported on Android. iOS saves to the app Documents/downloads folder.')
      return
    }

    try {
      const permission = await StorageAccessFramework.requestDirectoryPermissionsAsync()
      if (!permission.granted || !permission.directoryUri) {
        setMessage('Folder selection canceled.')
        return
      }
      setSelectedFolderUri(permission.directoryUri)
      setMessage('Folder selected. Files will save there.')
    } catch (error) {
      setStatus('error')
      setMessage('Could not open folder picker.')
    }
  }

  return (
    <SafeAreaView style={styles.safe}>
      <StatusBar barStyle="light-content" backgroundColor="#020617" />
      <ScrollView contentContainerStyle={styles.container}>
        <Text style={styles.title}>MP3 MP4 Downloader </Text>
        <Text style={styles.subtitle}>Wellcome  User</Text>

        <TextInput
          style={styles.input}
          placeholder="Paste video URL"
          placeholderTextColor="#94a3b8"
          value={url}
          onChangeText={setUrl}
        />

        <TouchableOpacity style={styles.primaryBtn} disabled={busy || !url.trim()} onPress={handleFetchFormats}>
          {busy && status === 'fetching' ? <ActivityIndicator color="#fff" /> : <Text style={styles.btnText}>Fetch Formats</Text>}
        </TouchableOpacity>

        <View style={styles.toggleRow}>
          <TouchableOpacity
            onPress={() => selectType('mp4')}
            style={[styles.toggleBtn, selectedType === 'mp4' && styles.toggleActive]}
          >
            <Text style={styles.toggleText}>MP4</Text>
          </TouchableOpacity>
          <TouchableOpacity
            onPress={() => selectType('mp3')}
            style={[styles.toggleBtn, selectedType === 'mp3' && styles.toggleActive]}
          >
            <Text style={styles.toggleText}>MP3</Text>
          </TouchableOpacity>
        </View>

        <Text style={styles.fixedPathLabel}>Save Location</Text>
        <Text style={styles.fixedPathValue}>{selectedFolderUri || fixedDownloadDir}</Text>
        <View style={styles.pathRow}>
          <TouchableOpacity style={styles.pathBtn} onPress={handlePickFolder}>
            <Text style={styles.pathBtnText}>Pick Folder</Text>
          </TouchableOpacity>
          <TouchableOpacity style={styles.pathBtn} onPress={() => setSelectedFolderUri('')}>
            <Text style={styles.pathBtnText}>Use Default</Text>
          </TouchableOpacity>
        </View>

        {title ? <Text style={styles.mediaTitle}>{title}</Text> : null}

        {availableFormats.length > 0 ? (
          <View style={styles.formatsContainer}>
            <Text style={styles.formatsTitle}>Available Formats</Text>
            <ScrollView style={styles.formatsScroll} showsVerticalScrollIndicator={false}>
              {availableFormats.map((format) => {
                const selected = format.format_id === selectedFormatId
                return (
                  <TouchableOpacity
                    key={format.format_id}
                    onPress={() => setSelectedFormatId(format.format_id)}
                    style={[styles.formatCard, selected && styles.formatCardSelected]}
                  >
                    <Text style={styles.formatLabel}>{labelForFormat(format)}</Text>
                    <Text style={styles.formatSize}>
                      {format.filesize ? `Size: ${formatBytes(format.filesize)}` : 'Size: Unknown'}
                    </Text>
                  </TouchableOpacity>
                )
              })}
            </ScrollView>
          </View>
        ) : null}

        <TouchableOpacity
          style={[styles.primaryBtn, (!selectedFormat || busy) && styles.primaryBtnDisabled]}
          disabled={!selectedFormat || busy}
          onPress={handleDownload}
        >
          {busy && status === 'downloading' ? <ActivityIndicator color="#fff" /> : <Text style={styles.btnText}>Download</Text>}
        </TouchableOpacity>

        <StatusCard status={status} message={message} progressText={progressText} />
      </ScrollView>
    </SafeAreaView>
  )
}

const styles = StyleSheet.create({
  safe: { flex: 1, backgroundColor: '#020617' },
  container: {
    padding: 16,
    paddingBottom: 28,
    paddingTop: Platform.OS === 'android' ? (StatusBar.currentHeight || 0) + 8 : 16,
  },
  title: { color: '#e2e8f0', fontSize: 24, fontWeight: '700' },
  subtitle: { color: '#94a3b8', marginBottom: 14 },
  input: {
    backgroundColor: '#0f172a',
    borderColor: '#334155',
    borderWidth: 1,
    color: '#f8fafc',
    borderRadius: 12,
    paddingHorizontal: 12,
    paddingVertical: 12,
    marginBottom: 10,
  },
  primaryBtn: {
    backgroundColor: '#2563eb',
    borderRadius: 12,
    paddingVertical: 12,
    alignItems: 'center',
    marginBottom: 10,
  },
  primaryBtnDisabled: {
    opacity: 0.45,
  },
  btnText: { color: 'white', fontWeight: '700' },
  toggleRow: { flexDirection: 'row', gap: 10, marginVertical: 10 },
  toggleBtn: {
    flex: 1,
    backgroundColor: '#0f172a',
    paddingVertical: 10,
    borderRadius: 10,
    borderColor: '#334155',
    borderWidth: 1,
    alignItems: 'center',
  },
  toggleActive: {
    borderColor: '#60a5fa',
    backgroundColor: '#1e3a8a',
  },
  toggleText: { color: '#e2e8f0', fontWeight: '700' },
  fixedPathLabel: { color: '#94a3b8', fontWeight: '600', marginBottom: 4 },
  fixedPathValue: { color: '#e2e8f0', marginBottom: 10, fontSize: 12 },
  pathRow: { flexDirection: 'row', gap: 10, marginBottom: 10 },
  pathBtn: {
    flex: 1,
    backgroundColor: '#0f172a',
    borderColor: '#334155',
    borderWidth: 1,
    borderRadius: 10,
    paddingVertical: 10,
    alignItems: 'center',
  },
  pathBtnText: { color: '#cbd5e1', fontWeight: '600' },
  mediaTitle: { color: '#cbd5e1', marginBottom: 8, fontSize: 16, fontWeight: '600' },
  formatsContainer: { marginTop: 10 },
  formatsTitle: { color: '#94a3b8', fontSize: 14, fontWeight: '600', marginBottom: 8, textAlign: 'center' },
  formatsScroll: { maxHeight: 200 },
  formatCard: {
    backgroundColor: '#0f172a',
    borderColor: '#334155',
    borderWidth: 1,
    borderRadius: 10,
    padding: 12,
    marginBottom: 8,
  },
  formatCardSelected: {
    borderColor: '#60a5fa',
    backgroundColor: '#1e293b',
  },
  formatLabel: { color: '#f8fafc', fontWeight: '600', fontSize: 14 },
  formatSize: { color: '#94a3b8', marginTop: 4, fontSize: 12 },
})
